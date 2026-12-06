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

    private var popupWidth: CGFloat {
        shouldShowSplitTranslation ? 600 : 360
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
        GlassEffectContainer(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                headerRow
                captureButton
                translationControlBar
                statusBanner

                if let latest = coordinator.latestItem {
                    if shouldShowSplitTranslation {
                        splitResultSection(latest)
                    } else {
                        singleResultCard(latest)
                    }
                } else {
                    emptyCard
                }

                Divider().opacity(0.28)
                footerRow
            }
            .padding(14)
        }
        .frame(width: popupWidth)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onChange(of: shouldShowSplitTranslation) { _, _ in
            onLayoutModeChanged()
        }
    }

    private var headerRow: some View {
        HStack {
            HStack(spacing: 6) {
                Image(systemName: "text.viewfinder")
                    .foregroundStyle(.tint)
                Text("LocalOCR Lite")
                    .font(.headline)
            }
            Spacer()
            Text(t("Intel macOS 26 极简版", "Intel macOS 26 Lite"))
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(.tint.opacity(0.14), in: Capsule())
                .foregroundStyle(.tint)
        }
    }

    private var captureButton: some View {
        let hovered = uiState.hoveredID == "lite-capture"
        return Button {
            closePopover()
            coordinator.startScreenshotOCR()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text(t("截屏识别", "Capture OCR"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(settings.hotKeyPreset.displayLabel)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.white.opacity(0.18), in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(hovered ? Color.accentColor.opacity(0.92) : Color.accentColor.opacity(0.80), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            uiState.hoveredID = hovering ? "lite-capture" : (uiState.hoveredID == "lite-capture" ? nil : uiState.hoveredID)
        }
    }

    private var translationControlBar: some View {
        HStack(spacing: 6) {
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

            Picker("", selection: activeLiteEngine) {
                ForEach(LiteTranslationEngine.allCases) { eng in
                    Text(eng.localizedShortLabel(lang)).tag(eng)
                }
            }
            .labelsHidden()
            .frame(width: 96)

            Button {
                settings.copyTranslationToClipboard.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: settings.copyTranslationToClipboard ? "checkmark.square.fill" : "square")
                        .foregroundStyle(settings.copyTranslationToClipboard ? Color.green : Color.secondary)
                    Text(t("写译文", "Copy"))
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

            Spacer(minLength: 0)
        }
    }

    private var statusBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: statusIcon)
                .foregroundStyle(statusTint)
            Text(statusText)
                .font(.caption)
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func splitResultSection(_ item: LiteOCRItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            // Left: Vision OCR
            VStack(alignment: .leading, spacing: 8) {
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
                .frame(height: 155)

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
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Right: Live Translation
            VStack(alignment: .leading, spacing: 8) {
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
                        .frame(maxWidth: .infinity, minHeight: 130, alignment: .center)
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
                            .frame(maxWidth: .infinity, minHeight: 130, alignment: .center)
                    }
                }
                .frame(height: 155)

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
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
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
            Text(t("按下 \(settings.hotKeyPreset.displayLabel) 截取屏幕文字并自动翻译", "Press \(settings.hotKeyPreset.displayLabel) to capture screen text & translate"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var footerRow: some View {
        HStack(spacing: 6) {
            LiteGlassPillButton(
                id: "lite-open-settings",
                title: t("设置", "Settings"),
                copiedTitle: nil,
                systemImage: "gearshape",
                uiState: uiState,
                compact: true,
                action: openSettings
            )
            LiteGlassPillButton(
                id: "lite-open-perms",
                title: t("权限与签名", "Permissions"),
                copiedTitle: nil,
                systemImage: "lock.shield",
                uiState: uiState,
                compact: true,
                action: openOnboarding
            )
            Spacer()
            LiteGlassPillButton(
                id: "lite-quit",
                title: t("退出", "Quit"),
                copiedTitle: nil,
                uiState: uiState,
                compact: true
            ) {
                NSApp.terminate(nil)
            }
        }
    }

    private var statusIcon: String {
        switch coordinator.status {
        case .idle: "checkmark.circle"
        case .capturing: "crop"
        case .analyzing: "sparkle.magnifyingglass"
        case .completed: "checkmark.circle.fill"
        case .emptyCapture: "text.viewfinder"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    private var statusTint: Color {
        switch coordinator.status {
        case .idle: .secondary
        case .capturing, .analyzing: .accentColor
        case .completed: .green
        case .emptyCapture: .orange
        case .error: .red
        }
    }

    private var statusText: String {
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
