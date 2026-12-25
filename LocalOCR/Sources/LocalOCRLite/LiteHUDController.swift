import AppKit
import LocalOCRCore
import SwiftUI

struct LiteHUDPayload {
    let title: String
    var badge: String?
    let preview: String
    var iconName = "checkmark.circle.fill"
    var tone: HUDNotice.Tone = .success
    var actions: [HUDAction] = []
}

@MainActor
final class LiteHUDController {
    private let coordinator: LiteOCRCoordinator
    private var panel: NSPanel?
    private var hostingView: NSHostingView<LiteHUDToastView>?
    private var dismissTask: Task<Void, Never>?
    private var isHovered = false
    private var isFadingOut = false
    private var stayAfterHover: Duration?

    init(coordinator: LiteOCRCoordinator) {
        self.coordinator = coordinator
    }

    func show(_ notice: HUDNotice) {
        show(
            payload: LiteHUDPayload(title: notice.title, preview: notice.detail, iconName: notice.symbolName, tone: notice.tone, actions: notice.actions),
            autoDismissAfter: notice.dwell
        )
    }

    func showTranslation(itemID: UUID, _ announcement: TranslationAnnouncement) {
        guard let notice = HUDNotice.translation(
            announcement,
            lang: coordinator.settings.appLanguage,
            retry: { [weak self] in
                self?.coordinator.translateItem(id: itemID, overwriteClipboardIfConfigured: true, origin: .hud)
            },
            copy: { [weak self] in
                self?.coordinator.copyTranslation(id: itemID)
                self?.dismissTask?.cancel()
                self?.hideHUD()
            }
        ) else {
            dismissTask?.cancel()
            hideHUD()
            return
        }
        show(notice)
    }

    private func show(payload: LiteHUDPayload, autoDismissAfter delay: Duration?) {
        let panel = ensurePanel()
        if let hostingView {
            hostingView.rootView = makeToastView(payload: payload)
            panel.setContentSize(hostingView.fittingSize)
        }
        stayAfterHover = delay == nil ? nil : HUDTiming.afterHover
        positionPanelAtTopCenter(panel)

        if !panel.isVisible || isFadingOut {
            isFadingOut = false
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

        let coordinator = self.coordinator
        func recapture(prominent: Bool) -> [HUDAction] {
            guard coordinator.lastInputWasCapture else { return [] }
            return [HUDAction(id: "recapture", title: t("重新截图", "Capture Again"), prominent: prominent) { coordinator.startScreenshotOCR() }]
        }

        switch status {
        case .idle:
            break
        case .capturing, .analyzing:
            dismissTask?.cancel()
            hideHUD()
        case .completed(let ms, _, let isVertJP):
            guard let latest = coordinator.latestItem else { return }
            let badge = isVertJP ? "\(ms) ms · \(t("竖排", "Vert"))" : "\(ms) ms"
            var actions: [HUDAction] = []
            if !coordinator.settings.autoTranslateScreenshot {
                actions.append(HUDAction(id: "translate", title: t("翻译", "Translate")) {
                    coordinator.translateItem(id: latest.id, overwriteClipboardIfConfigured: true, origin: .hud)
                })
            }
            show(payload: LiteHUDPayload(
                title: t("已复制到剪贴板 · Vision", "Copied to clipboard · Vision"),
                badge: badge,
                preview: HUDNotice.preview(latest.sourceText),
                actions: actions
            ), autoDismissAfter: HUDTiming.dwell(.seconds(3.0), actionCount: actions.count, failed: false))
        case .emptyCapture:
            let actions = recapture(prominent: true)
            show(payload: LiteHUDPayload(
                title: t("未检测到文字", "No text detected"),
                preview: t("所选区域内没有可识别的文字", "No recognizable text inside selection"),
                iconName: "text.viewfinder",
                tone: .warning,
                actions: actions
            ), autoDismissAfter: HUDTiming.dwell(.seconds(1.8), actionCount: actions.count, failed: true))
        case .error(let msg):
            var actions: [HUDAction] = []
            if coordinator.canRetryLast {
                actions.append(HUDAction(id: "retry", title: t("重试", "Retry"), prominent: true) { coordinator.retryLast() })
            }
            actions += recapture(prominent: actions.isEmpty)
            show(payload: LiteHUDPayload(
                title: t("识别失败", "OCR failed"),
                preview: msg,
                iconName: "exclamationmark.triangle.fill",
                tone: .error,
                actions: actions
            ), autoDismissAfter: HUDTiming.dwell(.seconds(3.2), actionCount: actions.count, failed: true))
        }
    }

    private func hideHUD() {
        guard let panel, panel.isVisible else { return }
        isFadingOut = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                // Shown again while fading out: leave it.
                guard let self, self.isFadingOut else { return }
                self.isFadingOut = false
                self.panel?.orderOut(nil)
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

        let placeholder = LiteHUDPayload(title: "Picktype Lite", preview: "")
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
            onHoverChanged: { [weak self] hovering in
                guard let self else { return }
                self.isHovered = hovering
                if hovering {
                    self.dismissTask?.cancel()
                } else {
                    self.scheduleDismiss(after: self.stayAfterHover)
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
}

struct LiteHUDToastView: View {
    let payload: LiteHUDPayload
    let lang: AppLanguage
    let onHoverChanged: (Bool) -> Void
    let onClose: () -> Void

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var tint: Color {
        switch payload.tone {
        case .progress: .accentColor
        case .success: .green
        case .warning: .orange
        case .error: .red
        }
    }

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.18))
                        .frame(width: 34, height: 34)
                    Image(systemName: payload.iconName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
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
                    ForEach(payload.actions) { action in
                        if action.prominent {
                            Button(action.title) { action.perform() }.buttonStyle(.glassProminent)
                        } else {
                            Button(action.title) { action.perform() }.buttonStyle(.glass)
                        }
                    }
                    .controlSize(.small)
                    .fixedSize()

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .accessibilityLabel(t("关闭", "Close"))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(width: payload.actions.count > 1 ? 480 : 420)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .padding(8)
        .onHover(perform: onHoverChanged)
    }
}
