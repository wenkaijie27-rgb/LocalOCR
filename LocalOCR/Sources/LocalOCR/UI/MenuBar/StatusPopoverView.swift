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

    private var isDropTargeted: Bool { uiState.popoverDropTargeted }

    private var shouldShowSplitTranslation: Bool {
        guard let latest = coordinator.latestItem else { return false }
        return settings.autoTranslateScreenshot || latest.translatedText != nil || latest.isTranslating
    }

    private var popupWidth: CGFloat {
        shouldShowSplitTranslation ? 620 : 372
    }

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                headerRow

                HoverMenuRow(id: "popover-capture", uiState: uiState, isProminent: true) {
                    closePopover()
                    coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false)
                } leading: {
                    HStack(spacing: 10) {
                        Image(systemName: "text.viewfinder")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("截屏识别")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                } trailing: {
                    Text(settings.hotKeyPreset.displayLabel)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.95))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.18), in: Capsule())
                }

                HStack(spacing: 8) {
                    HoverMenuRow(id: "popover-upload-batch", uiState: uiState, isProminent: false) {
                        openUploadBatch()
                    } leading: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("批量 OCR / 翻译 PDF…")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("PDF / 图片 / 文件夹")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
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

                    HoverMenuRow(id: "popover-upload-subtitle", uiState: uiState, isProminent: false) {
                        openUploadSubtitle()
                    } leading: {
                        HStack(spacing: 8) {
                            Image(systemName: "captions.bubble.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("视频生成字幕…")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("拖入音视频或 .srt / .ass 字幕")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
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

                translationControlBar

                statusBanner

                if let latest = coordinator.latestItem {
                    if shouldShowSplitTranslation {
                        splitResultSection(latest)
                    } else {
                        latestResultCard(latest)
                    }
                } else {
                    dropZoneCard
                }

                Divider()
                    .opacity(0.28)

                footerRow
            }
            .padding(14)
        }
        .frame(width: popupWidth)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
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

    private var headerRow: some View {
        HStack {
            HStack(spacing: 6) {
                Image(systemName: "sparkles.rectangle.stack")
                    .foregroundStyle(.tint)
                Text("LocalOCR")
                    .font(.headline)
            }
            Spacer()
            HStack(spacing: 6) {
                Circle()
                    .fill(mlxDotColor)
                    .frame(width: 7, height: 7)
                Text("MLX \(mlxManager.status.displayText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if mlxManager.status.isWarm {
                    HoverGlassPillButton(
                        id: "popover-unload",
                        title: "释放",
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

    private var translationControlBar: some View {
        HStack(spacing: 8) {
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
                    Text("截图翻译")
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

            Picker("", selection: $settings.translationTargetLang) {
                ForEach(TranslationLanguage.allCases) { lang in
                    Text(lang.displayName).tag(lang)
                }
            }
            .labelsHidden()
            .frame(width: 96)
            .onChange(of: settings.translationTargetLang) { _, _ in
                if settings.autoTranslateScreenshot, let latest = coordinator.latestItem {
                    coordinator.translateHistoryItem(id: latest.id)
                }
            }

            Button {
                settings.copyTranslationToClipboard.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: settings.copyTranslationToClipboard ? "checkmark.square.fill" : "square")
                        .foregroundStyle(settings.copyTranslationToClipboard ? Color.green : Color.secondary)
                    Text("剪贴板写译文")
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
            .help("开启后截屏完成自动将翻译结果（而非原文）写入剪贴板")

            if settings.translationPersona != .general {
                Text(settings.translationPersona.shortBadge)
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.tint.opacity(0.14), in: Capsule())
                    .foregroundStyle(.tint)
            }

            Spacer()
        }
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

    private func splitResultSection(_ item: OCRHistoryItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            // Left: OCR Original
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text("OCR 原文")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(item.engineLabel)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(.tint.opacity(0.16), in: Capsule())
                    if item.isVerticalJapanese {
                        Text("竖排")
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
                .frame(height: 145)

                HStack(spacing: 5) {
                    if item.mlxMarkdown != nil {
                        HoverGlassPillButton(
                            id: "popover-copy-md",
                            title: "复制 MD",
                            systemImage: "doc.richtext",
                            uiState: uiState,
                            compact: true
                        ) {
                            coordinator.copy(itemID: item.id, format: .markdown)
                        }
                    }
                    HoverGlassPillButton(
                        id: "popover-copy-txt",
                        title: "复制原文",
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
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Right: Translation Pane
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text("翻译结果")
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
                            Text("正在使用 \(settings.translationEngine.shortLabel) 翻译…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                    } else if let tr = item.translatedText, !tr.isEmpty {
                        Text(tr)
                            .font(.callout)
                            .lineSpacing(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    } else {
                        Text("点击下方“立即翻译”获取译文")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                    }
                }
                .frame(height: 145)

                HStack(spacing: 5) {
                    HoverGlassPillButton(
                        id: "popover-copy-tr",
                        title: "复制译文",
                        systemImage: "doc.on.clipboard.fill",
                        uiState: uiState,
                        compact: true
                    ) {
                        coordinator.copyTranslation(itemID: item.id)
                    }
                    .disabled((item.translatedText ?? "").isEmpty)

                    HoverGlassPillButton(
                        id: "popover-retranslate",
                        title: item.translatedText == nil ? "立即翻译" : "重翻",
                        copiedTitle: nil,
                        systemImage: "arrow.triangle.2.circlepath",
                        uiState: uiState,
                        compact: true
                    ) {
                        coordinator.translateHistoryItem(id: item.id)
                    }
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func latestResultCard(_ item: OCRHistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(item.engineLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.tint.opacity(0.16), in: Capsule())
                Text(item.activeFormat.displayName)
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
                        title: "复制 Markdown",
                        systemImage: "doc.richtext",
                        uiState: uiState,
                        compact: true
                    ) {
                        coordinator.copy(itemID: item.id, format: .markdown)
                    }
                }

                HoverGlassPillButton(
                    id: "popover-copy-txt",
                    title: "复制纯文本",
                    systemImage: "doc.on.clipboard",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.copy(itemID: item.id, format: .plainText)
                }

                HoverGlassPillButton(
                    id: "popover-translate-now",
                    title: "翻译",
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
            Text(isDropTargeted ? "松开立即开始 OCR / 翻译或生成字幕" : "拖入 PDF / 漫画 / 图片 / 视频即可自动识别或生成字幕")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var footerRow: some View {
        HStack(spacing: 5) {
            HoverGlassPillButton(
                id: "popover-open-window",
                title: "主窗",
                copiedTitle: nil,
                systemImage: "macwindow",
                uiState: uiState,
                compact: true,
                action: openMainWindow
            )
            HoverGlassPillButton(
                id: "popover-open-batch",
                title: "批量",
                copiedTitle: nil,
                systemImage: "square.stack",
                uiState: uiState,
                compact: true,
                action: openBatchWindow
            )
            HoverGlassPillButton(
                id: "popover-open-subtitle",
                title: "字幕",
                copiedTitle: nil,
                systemImage: "captions.bubble",
                uiState: uiState,
                compact: true,
                action: openSubtitleWindow
            )
            HoverGlassPillButton(
                id: "popover-open-settings",
                title: "设置",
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
                title: "退出",
                copiedTitle: nil,
                uiState: uiState,
                compact: true
            ) {
                NSApp.terminate(nil)
            }
        }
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
            return String(format: "字幕生成完成 (%d/%d, %.1fs) · 已存至 %@", completed, total, elapsed, summary)
        }

        switch batchManager.jobState {
        case .starting:
            return "正在准备批量 OCR 任务…"
        case .running(let p):
            return "\(p.stage) · \(p.currentFile) (\(p.currentPage)/\(p.totalPages) 页 · \(p.overallPercent)%)"
        case .completed(let completed, let total, let elapsed, _, _, let outputSummary):
            return String(format: "批量识别完成 (%d/%d, %.1fs) · 已存至 %@", completed, total, elapsed, outputSummary)
        default:
            break
        }

        switch coordinator.status {
        case .idle:
            return settings.copyTranslationToClipboard
                ? "就绪 · 截屏后自动翻译并写入译文到剪贴板"
                : "就绪 · 截屏识别 / 翻译 / 批量 PDF 或拖入视频生成字幕"
        case .capturing:
            return "正在框选屏幕区域…"
        case .analyzingVision:
            return "Apple Vision 极速识别中…"
        case .visionCopiedRefiningMLX(_, let reasons):
            return "已先复制快速文本 · MLX 精识别中（\(reasons.joined(separator: "、"))）"
        case .completedVision(let ms, let chars, _):
            return "已复制纯文本 · Vision · \(chars) 字 · \(ms) ms"
        case .completedMLX(let sec, let chars, let isMD, let overwritten, _):
            let fmt = isMD ? "Markdown" : "纯文本"
            let action = overwritten ? "已覆盖剪贴板" : "已生成 \(fmt)"
            return "\(action) · MLX · \(chars) 字 · \(String(format: "%.2fs", sec))"
        case .fallbackVision(let reason, _):
            return "MLX 不可用（\(reason)），保留 Vision 文本"
        case .emptyCapture:
            return "未检测到可识别文字"
        case .error(let msg):
            return "错误: \(msg)"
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
