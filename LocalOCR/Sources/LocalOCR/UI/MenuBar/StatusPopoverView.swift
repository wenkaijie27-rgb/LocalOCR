import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct StatusPopoverView: View {
    let coordinator: OCRCoordinator
    let batchManager: BatchOCRManager
    let subtitleManager: SubtitleManager
    let mlxManager: MLXServerManager
    @Bindable var settings: AppSettings
    let updateChecker: ModelUpdateChecker
    let uiState: UIInteractionState
    let closePopover: () -> Void
    let openUploadBatch: () -> Void
    let openUploadSubtitle: () -> Void
    let openBatchWindow: () -> Void
    let openSubtitleWindow: () -> Void
    let openMainWindow: () -> Void
    let openSettings: () -> Void
    let onDroppedURLs: ([URL]) -> Void
    let onLayoutModeChanged: () -> Void

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var isDropTargeted: Bool { uiState.popoverDropTargeted }

    private var shouldShowSplitTranslation: Bool {
        guard let latest = coordinator.latestItem else { return false }
        return settings.autoTranslateScreenshot || latest.translatedText != nil || latest.isTranslating
    }

    private enum PopoverRenderBlock: Identifiable {
        case single(PopoverWidgetID)
        case entryPair(PopoverWidgetID, PopoverWidgetID)

        var id: String {
            switch self {
            case .single(let w): return w.rawValue
            case .entryPair(let a, let b): return "\(a.rawValue)+\(b.rawValue)"
            }
        }
    }

    private func layoutBlocks(for widgets: [PopoverWidgetID], isCompact: Bool) -> [PopoverRenderBlock] {
        let active = widgets.isEmpty ? PopoverLayoutPreset.fullStudio.widgets : widgets
        guard !isCompact else {
            return active.map { .single($0) }
        }
        var blocks: [PopoverRenderBlock] = []
        var idx = 0
        while idx < active.count {
            let cur = active[idx]
            if idx + 1 < active.count {
                let nxt = active[idx + 1]
                let isEntryPair = (cur == .batchEntry && nxt == .subtitleEntry) || (cur == .subtitleEntry && nxt == .batchEntry)
                if isEntryPair {
                    blocks.append(.entryPair(cur, nxt))
                    idx += 2
                    continue
                }
            }
            blocks.append(.single(cur))
            idx += 1
        }
        return blocks
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let isCompact = width < 430
            let isSlender = width < 330
            let blocks = layoutBlocks(for: settings.popoverWidgets, isCompact: isCompact)

            GlassEffectContainer(spacing: 10) {
                VStack(alignment: .leading, spacing: 9) {
                    headerRow(isCompact: isCompact)
                        .padding(.horizontal, 13)
                        .padding(.top, 13)

                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(blocks) { block in
                                switch block {
                                case .entryPair(let first, let second):
                                    HStack(spacing: 8) {
                                        entryWidgetView(first, compact: false)
                                        entryWidgetView(second, compact: false)
                                    }
                                case .single(let widget):
                                    widgetView(widget, isCompact: isCompact, isSlender: isSlender)
                                }
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .macOSScrollGutter(leading: 13, trailing: 16, top: 2, bottom: 2, indicatorTrailing: 3, indicatorVertical: 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Divider()
                        .opacity(0.26)
                        .padding(.horizontal, 13)

                    footerRow(isSlender: isSlender)
                        .padding(.horizontal, 13)
                        .padding(.bottom, 13)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                PopoverResizeGrip()
                    .padding(.trailing, 3)
                    .padding(.bottom, 3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: shouldShowSplitTranslation) { _, _ in
            onLayoutModeChanged()
        }
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { uiState.popoverDropTargeted },
            set: { uiState.popoverDropTargeted = $0 }
        )) { providers in
            handleDrop(providers: providers)
        }
    }

    // MARK: - Header & Widgets

    private func headerRow(isCompact: Bool) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles.rectangle.stack")
                    .foregroundStyle(.tint)
                Text("LocalOCR")
                    .font(.headline)
            }
            Spacer()
            HStack(spacing: 5) {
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
    private func widgetView(_ widget: PopoverWidgetID, isCompact: Bool, isSlender: Bool) -> some View {
        switch widget {
        case .captureHero:
            captureHeroWidget(isCompact: isCompact)
        case .batchEntry, .subtitleEntry:
            entryWidgetView(widget, compact: isCompact)
        case .translationControls:
            translationControlBar(isCompact: isCompact, isSlender: isSlender)
        case .statusBanner:
            statusBanner
        case .latestResult:
            latestResultWidget(isCompact: isCompact)
        case .dropZone:
            dropZoneCard
        case .recentHistory:
            recentHistoryWidget
        case .mlxStatusBar:
            mlxStatusBarWidget
        }
    }

    private func captureHeroWidget(isCompact: Bool) -> some View {
        HStack {
            if !isCompact { Spacer(minLength: 0) }
            AppleTVParallaxButton(
                id: "popover-capture-parallax",
                store: uiState.parallaxStore,
                maxTiltDegrees: 5.5,
                maxOffset: 5.0,
                cornerRadius: 14,
                accentGlow: .accentColor,
                action: {
                    closePopover()
                    coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false)
                }
            ) { parallax, hovered in
                HStack(spacing: 10) {
                    Image(systemName: "text.viewfinder")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .offset(x: parallax.width * 1.1, y: parallax.height * 1.1)

                    Text(t("截屏识别", "Capture OCR"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .offset(x: parallax.width * 0.6, y: parallax.height * 0.6)

                    Spacer(minLength: 6)

                    Text(settings.activeHotKeyLabel)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.95))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.20), in: Capsule())
                        .offset(x: parallax.width * 0.4, y: parallax.height * 0.4)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(maxWidth: isCompact ? .infinity : 310)
                .background(
                    LinearGradient(
                        colors: [
                            Color.accentColor.opacity(hovered ? 0.96 : 0.85),
                            Color.accentColor.opacity(hovered ? 0.82 : 0.72),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(hovered ? 0.48 : 0.22), lineWidth: 1)
                }
            }
            if !isCompact { Spacer(minLength: 0) }
        }
    }

    @ViewBuilder
    private func entryWidgetView(_ widget: PopoverWidgetID, compact: Bool) -> some View {
        if widget == .batchEntry {
            HoverMenuRow(id: "popover-upload-batch", uiState: uiState, isProminent: false) {
                openUploadBatch()
            } leading: {
                HStack(spacing: 8) {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("批量 OCR / 翻译 PDF…", "Batch OCR / PDF…"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text(t("PDF / 漫画 / 图片 / 文件夹", "PDF / Manga / Images"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } trailing: {
                if !batchManager.items.isEmpty {
                    Text("\(batchManager.items.count)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.tint.opacity(0.18), in: Capsule())
                }
            }
        } else {
            HoverMenuRow(id: "popover-upload-subtitle", uiState: uiState, isProminent: false) {
                openUploadSubtitle()
            } leading: {
                HStack(spacing: 8) {
                    Image(systemName: "captions.bubble.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("视频生成字幕…", "Video Subtitles…"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text(t("音视频或 .srt / .ass 字幕", "Media or .srt / .ass"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } trailing: {
                if !subtitleManager.items.isEmpty {
                    Text("\(subtitleManager.items.count)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.tint.opacity(0.18), in: Capsule())
                }
            }
        }
    }

    @ViewBuilder
    private func translationControlBar(isCompact: Bool, isSlender: Bool) -> some View {
        if isCompact {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    autoTranslateToggleChip
                    targetLanguagePicker
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    copyTranslationToggleChip
                    if !isSlender && settings.translationPersona != .general {
                        personaBadge
                    }
                    Spacer(minLength: 0)
                }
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
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.tint.opacity(0.14), in: Capsule())
            .foregroundStyle(.tint)
    }

    private var statusBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: statusIconName)
                .foregroundStyle(statusTint)
                .symbolEffect(.pulse, isActive: isBusy)
            Text(statusHeadline)
                .font(.caption)
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func latestResultWidget(isCompact: Bool) -> some View {
        if let latest = coordinator.latestItem {
            if shouldShowSplitTranslation {
                splitResultSection(latest, isCompact: isCompact)
            } else {
                latestResultCard(latest)
            }
        } else {
            VStack(spacing: 5) {
                Image(systemName: "text.viewfinder")
                    .font(.body)
                    .foregroundStyle(.secondary)
                Text(t("按下 \(settings.activeHotKeyLabel) 开始截屏识别", "Press \(settings.activeHotKeyLabel) to capture screen text"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    @ViewBuilder
    private func splitResultSection(_ item: OCRHistoryItem, isCompact: Bool) -> some View {
        if isCompact {
            VStack(alignment: .leading, spacing: 8) {
                sourcePane(item, paneHeight: 105)
                translationPane(item, paneHeight: 105)
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                sourcePane(item, paneHeight: 148)
                translationPane(item, paneHeight: 148)
            }
        }
    }

    private func sourcePane(_ item: OCRHistoryItem, paneHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text(t("OCR 原文", "OCR Source"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(item.engineLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(.tint.opacity(0.16), in: Capsule())
                if item.isVerticalJapanese {
                    Text(t("竖排", "Vertical"))
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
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
            .frame(height: paneHeight)

            HStack(spacing: 5) {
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
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func translationPane(_ item: OCRHistoryItem, paneHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text(t("翻译结果", "Translation"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let eng = item.translationEngineLabel {
                    Text(eng)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.green.opacity(0.18), in: Capsule())
                }
                Spacer()
                Text(item.translationTargetLang ?? settings.translationTargetLang.shortBadge)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                if item.isTranslating {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(t("正在使用 \(settings.translationEngine.localizedShortLabel(lang)) 翻译…", "Translating via \(settings.translationEngine.localizedShortLabel(lang))…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: max(64, paneHeight - 25), alignment: .center)
                } else if let tr = item.translatedText, !tr.isEmpty {
                    Text(tr)
                        .font(.callout)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                } else {
                    Text(t("点击下方“立即翻译”获取译文", "Click \"Translate\" below"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: max(64, paneHeight - 25), alignment: .center)
                }
            }
            .macOSInnerTextScrollGutter()
            .frame(height: paneHeight)

            HStack(spacing: 5) {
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
                    title: item.translatedText == nil ? t("立即翻译", "Translate") : t("重翻", "Retry"),
                    copiedTitle: nil,
                    systemImage: "arrow.triangle.2.circlepath",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.translateHistoryItem(id: item.id)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func latestResultCard(_ item: OCRHistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(item.engineLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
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

            Text(item.previewLine)
                .font(.callout)
                .lineLimit(3)
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

            HStack(spacing: 6) {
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
        .padding(11)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var dropZoneCard: some View {
        VStack(spacing: 6) {
            Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "doc.viewfinder")
                .font(.title3)
                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
            Text(isDropTargeted
                ? t("松开立即开始 OCR / 翻译或生成字幕", "Release to start OCR / translation / subtitles")
                : t("拖入 PDF / 漫画 / 图片 / 视频即可自动识别或生成字幕", "Drop PDF, manga, image, or video to start"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var recentHistoryWidget: some View {
        let items = Array(coordinator.history.prefix(3))
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(t("最近识别记录", "Recent Captures"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(t("清空", "Clear")) {
                        coordinator.clearHistory()
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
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
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
            .padding(9)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var mlxStatusBarWidget: some View {
        HStack(spacing: 8) {
            Image(systemName: "cpu")
                .font(.caption)
                .foregroundStyle(.tint)
            Text("\(uiState.hardwareProfile.chipFamily.displayName(lang: lang)) · MLX \(mlxManager.status.localizedDisplayText(lang))")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if mlxManager.status.isWarm {
                HoverGlassPillButton(
                    id: "pop-mlx-unload-bar",
                    title: t("释放内存", "Unload"),
                    copiedTitle: nil,
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.unloadMLXMemory()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func footerRow(isSlender: Bool) -> some View {
        HStack(spacing: 5) {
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
                    uiState.selectedSettingsTab = .models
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

    private var statusIconName: String {
        if subtitleManager.jobState.isRunning { return "captions.bubble" }
        if batchManager.jobState.isRunning { return "doc.text.magnifyingglass" }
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
            return t("Apple Vision 极速识别中…", "Recognizing with Apple Vision…")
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
