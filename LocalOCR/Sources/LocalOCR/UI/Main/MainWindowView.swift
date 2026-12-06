import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    let coordinator: OCRCoordinator
    @Bindable var settings: AppSettings
    let mlxManager: MLXServerManager
    let updateChecker: ModelUpdateChecker
    let uiState: UIInteractionState
    let openSettings: () -> Void
    let onDroppedURLs: ([URL]) -> Void

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var isDropTargeted: Bool { uiState.mainDropTargeted }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 14) {
                topBar
                    .padding(.horizontal, 18)
                    .padding(.top, 18)

                heroCaptureButton
                    .padding(.horizontal, 18)

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        if let latest = coordinator.latestItem {
                            latestPreviewSection(latest)
                        } else {
                            emptyTipCard
                        }

                        if coordinator.history.count > 1 {
                            recentHistoryList
                        }
                    }
                    .padding(.vertical, 2)
                }
                .macOSScrollGutter(leading: 18, trailing: 20, top: 2, bottom: 18, indicatorTrailing: 4, indicatorVertical: 6)
            }
        }
        .background(backgroundAura)
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { uiState.mainDropTargeted },
            set: { uiState.mainDropTargeted = $0 }
        )) { providers in
            handleDrop(providers: providers)
        }
    }

    private var backgroundAura: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(nsColor: .windowBackgroundColor),
                    Color.accentColor.opacity(0.06),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color.cyan.opacity(0.10))
                .frame(width: 240, height: 240)
                .blur(radius: 56)
                .offset(x: -90, y: -120)
            Circle()
                .fill(Color.indigo.opacity(0.08))
                .frame(width: 220, height: 220)
                .blur(radius: 52)
                .offset(x: 100, y: 140)
        }
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.tint)
                Text("LocalOCR")
                    .font(.system(size: 14, weight: .semibold))
            }

            Spacer()

            HoverGlassPillButton(
                id: "main-mlx-status",
                title: "MLX · \(mlxManager.status.localizedDisplayText(lang))",
                copiedTitle: nil,
                systemImage: mlxManager.status.isWarm ? "flame.fill" : "moon.zzz",
                uiState: uiState,
                compact: true
            ) {
                if mlxManager.status.isWarm {
                    coordinator.unloadMLXMemory()
                }
            }
            .help(mlxManager.status.isWarm ? t("点击释放 MLX 占用的统一内存", "Click to unload MLX memory") : t("按需加载，闲置自动休眠", "Loads on demand and sleeps when idle"))

            HoverGlassPillButton(
                id: "main-open-settings",
                title: t("设置", "Settings"),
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
            .help(t("设置", "Settings"))
        }
    }

    private var heroCaptureButton: some View {
        AppleTVParallaxButton(
            id: "main-hero-capture",
            store: uiState.parallaxStore,
            maxTiltDegrees: 6.5,
            maxOffset: 7.5,
            cornerRadius: 24,
            accentGlow: .accentColor,
            isEnabled: !isBusy,
            action: {
                coordinator.startScreenshotOCR(hideMainWindowIfNeeded: true)
            }
        ) { parallax, hovered in
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(hovered ? 0.28 : 0.16))
                        .frame(width: 58, height: 58)
                    Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : heroIconName)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.tint)
                        .symbolEffect(.pulse, isActive: isBusy)
                }
                .offset(x: parallax.width * 1.15, y: parallax.height * 1.15)

                Text(isDropTargeted ? t("松开以识别文件", "Release to OCR") : heroTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .offset(x: parallax.width * 0.65, y: parallax.height * 0.65)

                HStack(spacing: 6) {
                    Text(heroSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !isBusy && !isDropTargeted {
                        Text(settings.activeHotKeyLabel)
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.primary.opacity(0.08), in: Capsule())
                    }
                }
                .offset(x: parallax.width * 0.45, y: parallax.height * 0.45)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 2)
                } else if hovered {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.5)
                }
            }
        }
    }

    private func latestPreviewSection(_ item: OCRHistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(item.engineLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.tint.opacity(0.16), in: Capsule())

                Text(item.activeFormat.localizedDisplayName(lang))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)

                if let reason = item.routingReasons.first {
                    Text("· \(reason)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if item.elapsedMs > 0 {
                    Text("\(item.elapsedMs) ms")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if item.isTranslating || item.translatedText != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 10) {
                        mainSourceScrollView(item)
                        Divider().opacity(0.25)
                        mainTranslationScrollView(item)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        mainSourceScrollView(item)
                        Divider().opacity(0.25)
                        mainTranslationScrollView(item)
                    }
                }
            } else {
                mainSourceScrollView(item)
            }

            HStack(spacing: 8) {
                if item.mlxMarkdown != nil {
                    HoverGlassPillButton(
                        id: "main-latest-md-\(item.id.uuidString)",
                        title: t("复制 MD", "Copy MD"),
                        copiedTitle: t("✓ 已复制", "✓ Copied"),
                        systemImage: "doc.richtext",
                        uiState: uiState
                    ) {
                        coordinator.copy(itemID: item.id, format: .markdown)
                    }
                }

                HoverGlassPillButton(
                    id: "main-latest-txt-\(item.id.uuidString)",
                    title: t("复制原文", "Copy Text"),
                    copiedTitle: t("✓ 已复制", "✓ Copied"),
                    systemImage: "doc.on.clipboard",
                    uiState: uiState
                ) {
                    coordinator.copy(itemID: item.id, format: .plainText)
                }

                if let tr = item.translatedText, !tr.isEmpty {
                    HoverGlassPillButton(
                        id: "main-latest-copytr-\(item.id.uuidString)",
                        title: t("复制译文", "Copy Trans"),
                        copiedTitle: t("✓ 已复制", "✓ Copied"),
                        systemImage: "doc.on.clipboard.fill",
                        uiState: uiState
                    ) {
                        coordinator.copyTranslation(itemID: item.id)
                    }
                }

                HoverGlassPillButton(
                    id: "main-latest-tr-\(item.id.uuidString)",
                    title: item.translatedText == nil ? t("翻译", "Translate") : t("重翻", "Retry"),
                    copiedTitle: nil,
                    systemImage: "character.bubble",
                    uiState: uiState
                ) {
                    coordinator.translateHistoryItem(id: item.id)
                }

                Spacer()

                if item.mlxMarkdown == nil && !item.isRefiningMLX {
                    HoverGlassPillButton(
                        id: "main-latest-mlx-\(item.id.uuidString)",
                        title: t("用 MLX 重识", "Refine via MLX"),
                        copiedTitle: nil,
                        systemImage: "sparkles",
                        uiState: uiState
                    ) {
                        coordinator.reprocessWithMLX(itemID: item.id)
                    }
                }
            }
        }
        .padding(14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func mainSourceScrollView(_ item: OCRHistoryItem) -> some View {
        ScrollView {
            Text(item.currentText.isEmpty ? t("（无文本）", "(Empty)") : item.currentText)
                .font(.system(size: 13, design: item.activeFormat == .markdown ? .monospaced : .default))
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .macOSInnerTextScrollGutter()
        .frame(minHeight: 80, maxHeight: 165)
    }

    private func mainTranslationScrollView(_ item: OCRHistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(t("译文", "Translation"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let eng = item.translationEngineLabel {
                    Text(eng)
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.18), in: Capsule())
                }
                Spacer()
            }
            ScrollView {
                if item.isTranslating {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(t("翻译中…", "Translating…")).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 70, alignment: .center)
                } else {
                    Text(item.translatedText ?? "")
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            .macOSInnerTextScrollGutter()
            .frame(minHeight: 68, maxHeight: 145)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyTipCard: some View {
        VStack(spacing: 8) {
            Text(t("截取屏幕任意区域，自动写入剪贴板", "Capture any screen area and copy text automatically"))
                .font(.callout.weight(.medium))
            Text(t("短文本由 Apple Vision 毫秒级直出；表格、公式或复杂排版先秒出快速文本，再由 MLX 自动升级为 Markdown。也可直接拖入图片或 PDF。", "Apple Vision extracts text in milliseconds; complex tables/math auto-upgrade to Markdown via MLX. You can also drop images, PDFs, or videos here."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var recentHistoryList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(t("最近识别", "Recent History"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                HoverGlassPillButton(
                    id: "main-clear-history",
                    title: t("清空", "Clear"),
                    copiedTitle: nil,
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.clearHistory()
                }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 10) {
                ForEach(Array(coordinator.history.dropFirst())) { item in
                    historyCard(item)
                }
            }
        }
    }

    private func historyCard(_ item: OCRHistoryItem) -> some View {
        let cardID = "history-card-\(item.id.uuidString)"
        let isCardHovered = uiState.hoveredID == cardID

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(item.activeFormat == .markdown ? "MD" : "TXT")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))

                Text(item.engineLabel)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)

                Spacer()

                Text(Self.timeFormatter.string(from: item.timestamp))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                if item.elapsedMs > 0 {
                    Text("· \(item.elapsedMs) ms")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Text(item.previewLine)
                .font(.system(size: 12.5))
                .lineLimit(2)
                .lineSpacing(2.5)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                HoverGlassPillButton(
                    id: "history-copy-\(item.id.uuidString)",
                    title: item.activeFormat == .markdown ? t("复制 MD", "Copy MD") : t("复制", "Copy"),
                    copiedTitle: t("✓ 已复制", "✓ Copied"),
                    systemImage: "doc.on.clipboard",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.copy(itemID: item.id, format: item.activeFormat)
                }

                if item.mlxMarkdown != nil && item.activeFormat == .markdown {
                    HoverGlassPillButton(
                        id: "history-copy-txt-\(item.id.uuidString)",
                        title: t("纯文本", "Plain"),
                        copiedTitle: t("✓ 已复制", "✓ Copied"),
                        uiState: uiState,
                        compact: true
                    ) {
                        coordinator.copy(itemID: item.id, format: .plainText)
                    }
                } else if item.mlxMarkdown == nil && !item.isRefiningMLX {
                    HoverGlassPillButton(
                        id: "history-mlx-\(item.id.uuidString)",
                        title: t("MLX 重识", "MLX"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        coordinator.reprocessWithMLX(itemID: item.id)
                    }
                }
                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isCardHovered ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.06),
                    lineWidth: 1
                )
        }
        .animation(.easeOut(duration: 0.14), value: isCardHovered)
        .onHover { hovering in
            if hovering {
                uiState.hoveredID = cardID
            } else if uiState.hoveredID == cardID {
                uiState.hoveredID = nil
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private var isBusy: Bool {
        switch coordinator.status {
        case .capturing, .analyzingVision, .visionCopiedRefiningMLX: true
        default: false
        }
    }

    private var heroIconName: String {
        switch coordinator.status {
        case .capturing: "crop"
        case .analyzingVision: "sparkle.magnifyingglass"
        case .visionCopiedRefiningMLX: "sparkles"
        default: "text.viewfinder"
        }
    }

    private var heroTitle: String {
        switch coordinator.status {
        case .capturing: t("正在框选区域…", "Selecting Region…")
        case .analyzingVision: t("Vision 识别中…", "Vision OCR…")
        case .visionCopiedRefiningMLX: t("MLX 精识别中…", "Refining via MLX…")
        default: t("截屏识别", "Capture Screen")
        }
    }

    private var heroSubtitle: String {
        switch coordinator.status {
        case .capturing: t("框选文字或按空格选取窗口，Esc 取消", "Drag to select region or press Space for window, Esc cancels")
        case .analyzingVision: t("正在调用 Apple Neural Engine", "Running on Apple Neural Engine")
        case .visionCopiedRefiningMLX: t("已先复制快速文本，完成后自动覆盖为 Markdown", "Quick text copied; upgrading to Markdown via MLX")
        default: t("智能调度 Vision / MLX · 自动写入剪贴板", "Smart Vision / MLX · Auto-copy to Clipboard")
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
            Task { @MainActor in
                let ext = url.pathExtension.lowercased()
                var isDir: ObjCBool = false
                let dirFlag = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
                if dirFlag || SubtitleManager.supportedMediaExtensions.contains(ext) {
                    onDroppedURLs([url])
                } else {
                    coordinator.processDroppedFile(url)
                }
            }
        }
        return true
    }
}
