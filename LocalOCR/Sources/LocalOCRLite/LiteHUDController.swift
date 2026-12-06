import AppKit
import LocalOCRCore
import SwiftUI

public struct LiteHUDPayload: Equatable, Sendable {
    public let title: String
    public let badge: String?
    public let preview: String
    public let iconName: String
    public let isError: Bool
    public let latestItemID: UUID?
    public let canTranslate: Bool
    public let hasTranslation: Bool

    public init(
        title: String,
        badge: String? = nil,
        preview: String,
        iconName: String = "checkmark.circle.fill",
        isError: Bool = false,
        latestItemID: UUID? = nil,
        canTranslate: Bool = false,
        hasTranslation: Bool = false
    ) {
        self.title = title
        self.badge = badge
        self.preview = preview
        self.iconName = iconName
        self.isError = isError
        self.latestItemID = latestItemID
        self.canTranslate = canTranslate
        self.hasTranslation = hasTranslation
    }
}

@MainActor
final class LiteHUDController {
    private let coordinator: LiteOCRCoordinator
    private var panel: NSPanel?
    private var hostingView: NSHostingView<LiteHUDToastView>?
    private var dismissTask: Task<Void, Never>?
    private var isHovered = false
    private var currentPayload: LiteHUDPayload?

    init(coordinator: LiteOCRCoordinator) {
        self.coordinator = coordinator
    }

    func show(payload: LiteHUDPayload, autoDismissAfter delay: Duration = .seconds(3.2)) {
        currentPayload = payload
        let panel = ensurePanel()
        hostingView?.rootView = makeToastView(payload: payload)
        positionPanelAtTopCenter(panel)

        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                panel.animator().alphaValue = 1
            }
        }
        scheduleDismiss(after: delay)
    }

    func handleStatusChange(_ status: LiteOCRStatus) {
        let lang = coordinator.settings.appLanguage
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

        switch status {
        case .idle, .capturing:
            break
        case .analyzing:
            dismissTask?.cancel()
            hideHUD()
        case .completed(let ms, _, let isVertJP):
            guard let latest = coordinator.latestItem else { return }
            let clipped = Self.makePreview(latest.sourceText)
            let badge = isVertJP ? "\(ms) ms · \(t("竖排", "Vert"))" : "\(ms) ms"
            show(payload: LiteHUDPayload(
                title: t("已复制到剪贴板 · Vision", "Copied to clipboard · Vision"),
                badge: badge,
                preview: clipped,
                iconName: "checkmark.circle.fill",
                isError: false,
                latestItemID: latest.id,
                canTranslate: !coordinator.settings.autoTranslateScreenshot,
                hasTranslation: !(latest.translatedText ?? "").isEmpty
            ), autoDismissAfter: .seconds(3.0))
        case .emptyCapture:
            show(payload: LiteHUDPayload(
                title: t("未检测到文字", "No text detected"),
                badge: nil,
                preview: t("所选区域内没有可识别的文本内容", "No recognizable text inside selection"),
                iconName: "text.viewfinder",
                isError: false
            ), autoDismissAfter: .seconds(1.8))
        case .error(let msg):
            show(payload: LiteHUDPayload(
                title: t("截图识别失败", "OCR failed"),
                badge: nil,
                preview: msg,
                iconName: "exclamationmark.triangle.fill",
                isError: true
            ), autoDismissAfter: .seconds(3.2))
        }
    }

    private func hideHUD() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                self?.panel?.orderOut(nil)
            }
        }
    }

    private func scheduleDismiss(after delay: Duration?) {
        dismissTask?.cancel()
        dismissTask = nil
        guard let delay, !isHovered else { return }
        dismissTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.hideHUD()
            } catch {
                // Cancelled
            }
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 108),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.isMovableByWindowBackground = true

        let placeholder = LiteHUDPayload(title: "LocalOCR Lite", preview: "")
        let hosting = NSHostingView(rootView: makeToastView(payload: placeholder))
        hosting.frame = newPanel.contentView?.bounds ?? .zero
        hosting.autoresizingMask = [.width, .height]
        newPanel.contentView = hosting

        self.hostingView = hosting
        self.panel = newPanel
        return newPanel
    }

    private func makeToastView(payload: LiteHUDPayload) -> LiteHUDToastView {
        LiteHUDToastView(
            payload: payload,
            lang: coordinator.settings.appLanguage,
            onCopyTranslation: { [weak self] in
                if let id = payload.latestItemID {
                    self?.coordinator.copyTranslation(id: id)
                }
            },
            onTranslateNow: { [weak self] in
                if let id = payload.latestItemID {
                    self?.coordinator.translateItem(id: id, overwriteClipboardIfConfigured: true)
                }
            },
            onHoverChanged: { [weak self] hovering in
                guard let self else { return }
                self.isHovered = hovering
                if hovering {
                    self.dismissTask?.cancel()
                } else {
                    self.scheduleDismiss(after: .seconds(1.8))
                }
            },
            onClose: { [weak self] in
                self?.dismissTask?.cancel()
                self?.hideHUD()
            }
        )
    }

    private func positionPanelAtTopCenter(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }

        let visible = screen.visibleFrame
        let size = panel.frame.size
        let x = visible.midX - size.width * 0.5
        let y = visible.maxY - size.height - 18
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    static func makePreview(_ text: String) -> String {
        let singleLine = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        if singleLine.count <= 120 { return singleLine }
        return String(singleLine.prefix(120)) + "…"
    }
}

struct LiteHUDToastView: View {
    let payload: LiteHUDPayload
    let lang: AppLanguage
    let onCopyTranslation: () -> Void
    let onTranslateNow: () -> Void
    let onHoverChanged: (Bool) -> Void
    let onClose: () -> Void

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill((payload.isError ? Color.red : Color.green).opacity(0.18))
                        .frame(width: 34, height: 34)
                    Image(systemName: payload.iconName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(payload.isError ? Color.red : Color.green)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(payload.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        if let badge = payload.badge {
                            Text(badge)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.white.opacity(0.14), in: Capsule())
                        }
                    }

                    if !payload.preview.isEmpty {
                        Text(payload.preview)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    if payload.hasTranslation {
                        Button(t("复制译文", "Copy Trans"), action: onCopyTranslation)
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    } else if payload.canTranslate {
                        Button(t("翻译", "Translate"), action: onTranslateNow)
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    }

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(width: 420)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .padding(8)
        .onHover(perform: onHoverChanged)
    }
}
