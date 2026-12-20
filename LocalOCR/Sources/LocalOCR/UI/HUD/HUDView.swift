import LocalOCRCore
import SwiftUI

struct HUDView: View {
    let coordinator: OCRCoordinator
    let overrideTitle: String?
    let overridePreview: String?
    let onHoverChanged: (Bool) -> Void
    let onClose: () -> Void

    private var lang: AppLanguage { coordinator.settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                iconBadge

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(titleText)
                            .font(.body.weight(.semibold))
                            .lineLimit(1)
                        if let badge = timingBadge {
                            Text(badge)
                                .font(.caption2.monospaced().weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.white.opacity(0.14), in: Capsule())
                        }
                    }

                    if let subtitle = subtitleText, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 4)

                actionButtons
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(width: 420)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(8)
        .onHover { hovering in
            onHoverChanged(hovering)
        }
    }

    @ViewBuilder
    private var iconBadge: some View {
        ZStack {
            Circle()
                .fill(accentColor.opacity(0.18))
                .frame(width: 34, height: 34)
            Image(systemName: iconName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accentColor)
                .symbolEffect(.pulse, isActive: isRefining)
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 8) {
            if let latest = coordinator.latestItem {
                switch coordinator.status {
                case .completedVision:
                    Button(t("精识别", "Refine")) {
                        coordinator.reprocessWithMLX(itemID: latest.id)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                case .completedMLX(_, _, let isMD, let overwritten, _):
                    if !overwritten {
                        Button(isMD ? t("复制 MD", "Copy MD") : t("复制", "Copy")) {
                            coordinator.copy(itemID: latest.id, format: isMD ? .markdown : .plainText)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                    } else if isMD {
                        Button(t("纯文本", "Plain")) {
                            coordinator.copy(itemID: latest.id, format: .plainText)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                default:
                    EmptyView()
                }
            }

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
    }

    private var isRefining: Bool {
        if case .visionCopiedRefiningMLX = coordinator.status { return true }
        return false
    }

    private var iconName: String {
        switch coordinator.status {
        case .visionCopiedRefiningMLX: "sparkles"
        case .completedVision: "checkmark.circle.fill"
        case .completedMLX(_, _, let isMD, _, _): isMD ? "doc.richtext.fill" : "checkmark.seal.fill"
        case .fallbackVision, .error: "exclamationmark.triangle.fill"
        case .emptyCapture: "text.viewfinder"
        default: "text.viewfinder"
        }
    }

    private var accentColor: Color {
        switch coordinator.status {
        case .visionCopiedRefiningMLX: .cyan
        case .completedVision, .completedMLX: .green
        case .fallbackVision, .emptyCapture: .orange
        case .error: .red
        default: .accentColor
        }
    }

    private var titleText: String {
        if let overrideTitle, !overrideTitle.isEmpty {
            return overrideTitle
        }
        switch coordinator.status {
        case .visionCopiedRefiningMLX:
            return t("已复制快速文本 · MLX 精识别中…", "Quick text copied · Refining via MLX…")
        case .completedVision:
            return t("已复制到剪贴板 · Vision", "Copied to clipboard · Vision")
        case .completedMLX(_, _, let isMD, let overwritten, _):
            if overwritten {
                return isMD ? t("已更新剪贴板 Markdown · MLX", "Clipboard updated: Markdown · MLX") : t("已更新剪贴板纯文本 · MLX", "Clipboard updated: Text · MLX")
            }
            return isMD ? t("Markdown 已就绪 · MLX", "Markdown ready · MLX") : t("MLX 识别完成", "MLX OCR complete")
        case .fallbackVision:
            return t("已保留 Vision 快速文本", "Kept Vision quick text")
        case .emptyCapture:
            return t("未检测到文字", "No text detected")
        case .error:
            return t("识别失败", "OCR failed")
        default:
            return "LocalOCR"
        }
    }

    private var timingBadge: String? {
        if overrideTitle != nil { return nil }
        switch coordinator.status {
        case .completedVision(let ms, _, _):
            return "\(ms) ms"
        case .completedMLX(let sec, _, _, _, _):
            return String(format: "%.2fs", sec)
        default:
            return nil
        }
    }

    private var subtitleText: String? {
        if let overridePreview, !overridePreview.isEmpty {
            return overridePreview
        }
        switch coordinator.status {
        case .visionCopiedRefiningMLX(let preview, let reasons):
            let reason = reasons.first ?? t("复杂排版", "Complex layout")
            return "[\(reason)] \(preview)"
        case .completedVision(_, _, let preview):
            return preview
        case .completedMLX(_, _, _, let overwritten, let preview):
            if !overwritten {
                return t("剪贴板已有新内容，未自动覆盖 · \(preview)", "Clipboard changed by user, kept · \(preview)")
            }
            return preview
        case .fallbackVision(let reason, _):
            return "\(t("MLX 兜底回退", "MLX fallback")): \(reason)"
        case .emptyCapture:
            return t("所选区域内没有可识别的文字", "No recognizable text inside selection")
        case .error(let msg):
            return msg
        default:
            return nil
        }
    }
}
