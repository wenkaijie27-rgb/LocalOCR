import LocalOCRCore
import SwiftUI

struct LitePopoverView: View {
    let coordinator: LiteOCRCoordinator
    @Bindable var settings: AppSettings
    let uiState: LiteInteractionState
    let closePopover: () -> Void
    let openSettings: () -> Void
    let openOnboarding: () -> Void
    let onLayoutModeChanged: () -> Void

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var shouldShowSplitTranslation: Bool {
        guard let latest = coordinator.latestItem else { return false }
        return settings.autoTranslateScreenshot || latest.translatedText != nil || latest.isTranslating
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

    var body: some View {
        let widgets = settings.litePopoverWidgets.isEmpty ? PopoverWidgetID.liteDefaultWidgets : settings.litePopoverWidgets

        GeometryReader { geo in
            let width = geo.size.width
            let isCompact = width < 430
            let isSlender = width < 330

            GlassEffectContainer(spacing: 10) {
                VStack(alignment: .leading, spacing: 9) {
                    headerRow(isSlender: isSlender)
                        .padding(.horizontal, 13)
                        .padding(.top, 13)

                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(widgets) { widget in
                                liteWidgetView(widget, isCompact: isCompact, isSlender: isSlender)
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
    }

    private func headerRow(isSlender: Bool) -> some View {
        HStack {
            HStack(spacing: 6) {
                Image(systemName: "text.viewfinder")
                    .foregroundStyle(.tint)
                Text("LocalOCR Lite")
                    .font(.headline)
                    .lineLimit(1)
            }
            Spacer()
            if !isSlender {
                Text(t("Intel macOS 26 极简版", "Intel macOS 26 Lite"))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(.tint.opacity(0.14), in: Capsule())
                    .foregroundStyle(.tint)
            }
        }
    }

    @ViewBuilder
    private func liteWidgetView(_ widget: PopoverWidgetID, isCompact: Bool, isSlender: Bool) -> some View {
        switch widget {
        case .captureHero:
            captureButton(isCompact: isCompact)
        case .translationControls:
            translationControlBar(isCompact: isCompact, isSlender: isSlender)
        case .statusBanner:
            statusBanner
        case .latestResult:
            latestResultSection(isCompact: isCompact)
        case .recentHistory:
            recentHistoryCard
        default:
            EmptyView()
        }
    }

    private func captureButton(isCompact: Bool) -> some View {
        HStack {
            if !isCompact { Spacer(minLength: 0) }
            AppleTVParallaxButton(
                id: "lite-capture-parallax",
                store: uiState.parallaxStore,
                maxTiltDegrees: 5.5,
                maxOffset: 5.0,
                cornerRadius: 14,
                accentGlow: .accentColor,
                action: {
                    closePopover()
                    coordinator.startScreenshotOCR()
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
                .frame(maxWidth: isCompact ? .infinity : 300)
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
    private func translationControlBar(isCompact: Bool, isSlender: Bool) -> some View {
        if isCompact {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    autoTranslateToggle
                    targetLangPicker
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    enginePicker
                    copyTranslationToggle(compactLabel: isSlender)
                    Spacer(minLength: 0)
                }
            }
        } else {
            HStack(spacing: 6) {
                autoTranslateToggle
                targetLangPicker
                enginePicker
                copyTranslationToggle(compactLabel: false)
                Spacer(minLength: 0)
            }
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
            .padding(.horizontal, 7)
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
            .padding(.horizontal, 7)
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
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func latestResultSection(isCompact: Bool) -> some View {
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
                liteSourcePane(item, height: 105)
                liteTranslationPane(item, height: 105)
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                liteSourcePane(item, height: 150)
                liteTranslationPane(item, height: 150)
            }
        }
    }

    private func liteSourcePane(_ item: LiteOCRItem, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text(t("OCR 原文", "OCR Source"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("Vision")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(.tint.opacity(0.16), in: Capsule())
                if item.isVerticalJapanese {
                    Text(t("竖排", "Vert"))
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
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
            .frame(height: height)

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
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func liteTranslationPane(_ item: LiteOCRItem, height: CGFloat) -> some View {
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
                Text(item.targetLangBadge ?? settings.translationTargetLang.shortBadge)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                if item.isTranslating {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(t("正在翻译…", "Translating…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: max(60, height - 25), alignment: .center)
                } else if let tr = item.translatedText, !tr.isEmpty {
                    Text(tr)
                        .font(.callout)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                } else {
                    Text(t("点击下方“立即翻译”", "Click \"Translate\" below"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: max(60, height - 25), alignment: .center)
                }
            }
            .macOSInnerTextScrollGutter()
            .frame(height: height)

            HStack(spacing: 6) {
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
                    title: item.translatedText == nil ? t("立即翻译", "Translate") : t("重翻", "Retry"),
                    copiedTitle: nil,
                    systemImage: "arrow.triangle.2.circlepath",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.translateItem(id: item.id)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func singleResultCard(_ item: LiteOCRItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Apple Vision")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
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
            .frame(height: 110)

            HStack(spacing: 6) {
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
        .padding(11)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var emptyCard: some View {
        VStack(spacing: 6) {
            Image(systemName: "camera.viewfinder")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(t("按下 \(settings.activeHotKeyLabel) 截取屏幕文字并自动翻译", "Press \(settings.activeHotKeyLabel) to capture screen text & translate"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var recentHistoryCard: some View {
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
                    HStack(spacing: 6) {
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
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
            .padding(9)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func footerRow(isSlender: Bool) -> some View {
        HStack(spacing: 6) {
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
            return t("Apple Vision 极速识别中…", "Recognizing via Apple Vision…")
        case .completed(let ms, let chars, _):
            return t("已复制 · \(chars) 字 · \(ms) ms", "Copied · \(chars) chars · \(ms) ms")
        case .emptyCapture:
            return t("未检测到可识别文字", "No text detected")
        case .error(let msg):
            return "\(t("错误", "Error")): \(msg)"
        }
    }
}
