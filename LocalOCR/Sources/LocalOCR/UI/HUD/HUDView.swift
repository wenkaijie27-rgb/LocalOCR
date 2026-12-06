import LocalOCRCore
import SwiftUI

struct HUDView: View {
    let coordinator: OCRCoordinator
    let onHoverChanged: (Bool) -> Void
    let onClose: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                iconBadge

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(titleText)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        if let badge = timingBadge {
                            Text(badge)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.white.opacity(0.14), in: Capsule())
                        }
                    }

                    if let subtitle = subtitleText, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 4)

                actionButtons
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(width: 420)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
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
        HStack(spacing: 6) {
            if let latest = coordinator.latestItem {
                switch coordinator.status {
                case .completedVision:
                    Button("MLX 重识") {
                        coordinator.reprocessWithMLX(itemID: latest.id)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                case .completedMLX(_, _, let isMD, let overwritten, _):
                    if !overwritten {
                        Button(isMD ? "复制 MD" : "复制") {
                            coordinator.copy(itemID: latest.id, format: isMD ? .markdown : .plainText)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                    } else if isMD {
                        Button("纯文本") {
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
        switch coordinator.status {
        case .visionCopiedRefiningMLX:
            return "已复制快速文本 · MLX 精识别中…"
        case .completedVision:
            return "已复制纯文本 · Vision"
        case .completedMLX(_, _, let isMD, let overwritten, _):
            if overwritten {
                return isMD ? "已更新 Markdown · MLX" : "已更新纯文本 · MLX"
            }
            return isMD ? "Markdown 已就绪 · MLX" : "MLX 识别完成"
        case .fallbackVision:
            return "已保留 Vision 快速文本"
        case .emptyCapture:
            return "未检测到文字"
        case .error:
            return "识别失败"
        default:
            return "LocalOCR"
        }
    }

    private var timingBadge: String? {
        switch coordinator.status {
        case .completedVision(let ms, _, _):
            "\(ms) ms"
        case .completedMLX(let sec, _, _, _, _):
            String(format: "%.2fs", sec)
        default:
            nil
        }
    }

    private var subtitleText: String? {
        switch coordinator.status {
        case .visionCopiedRefiningMLX(let preview, let reasons):
            let reason = reasons.first ?? "复杂排版"
            return "[\(reason)] \(preview)"
        case .completedVision(_, _, let preview):
            return preview
        case .completedMLX(_, _, _, let overwritten, let preview):
            if !overwritten {
                return "剪贴板已有新内容，未自动覆盖 · \(preview)"
            }
            return preview
        case .fallbackVision(let reason, _):
            return "MLX 兜底回退: \(reason)"
        case .emptyCapture:
            return "所选区域内没有可识别的文字"
        case .error(let msg):
            return msg
        default:
            return nil
        }
    }
}
