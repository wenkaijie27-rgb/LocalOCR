import AppKit
import LocalOCRCore
import SwiftUI

@MainActor
final class HUDController {
    private let coordinator: OCRCoordinator
    private var panel: NSPanel?
    private var hostingView: NSHostingView<HUDView>?
    private var dismissTask: Task<Void, Never>?
    private var isHovered = false
    private var isFadingOut = false
    /// What the HUD shows. A copy, because the coordinator goes back to idle while the HUD is still up.
    private var shownStatus: OCRStatus = .idle
    private var notice: HUDNotice?
    private var stayAfterHover: Duration?

    init(coordinator: OCRCoordinator) {
        self.coordinator = coordinator
    }

    func handleStatusChange(_ status: OCRStatus) {
        switch status {
        case .idle:
            // The status resets by itself after a moment; the HUD keeps its own time. Only a HUD that
            // waits for a result (now cancelled) has to go.
            if notice == nil, dismissTask == nil, !isHovered { hideHUD() }
            return
        case .capturing:
            notice = nil
            dismissTask?.cancel()
            dismissTask = nil
            hideHUD()
            return
        case .analyzingVision:
            return
        default:
            break
        }
        notice = nil
        shownStatus = status
        let count = statusActions(for: status).count
        switch status {
        case .visionCopiedRefiningMLX: showHUD(autoDismissAfter: nil)
        case .completedVision: showHUD(autoDismissAfter: HUDTiming.dwell(.seconds(2.8), actionCount: count, failed: false))
        case .completedMLX: showHUD(autoDismissAfter: HUDTiming.dwell(.seconds(3.6), actionCount: count, failed: false))
        case .emptyCapture: showHUD(autoDismissAfter: HUDTiming.dwell(.seconds(1.8), actionCount: count, failed: true))
        default: showHUD(autoDismissAfter: HUDTiming.dwell(.seconds(3.2), actionCount: count, failed: true))
        }
    }

    func show(_ notice: HUDNotice) {
        self.notice = notice
        showHUD(autoDismissAfter: notice.dwell)
    }

    func showTranslation(itemID: UUID, _ announcement: TranslationAnnouncement) {
        guard let notice = HUDNotice.translation(
            announcement,
            lang: coordinator.settings.appLanguage,
            retry: { [weak self] in
                self?.coordinator.translateHistoryItem(id: itemID, overwriteClipboardIfConfigured: true, origin: .hud)
            },
            copy: { [weak self] in
                self?.coordinator.copyTranslation(itemID: itemID)
                self?.close()
            }
        ) else {
            close()
            return
        }
        show(notice)
    }

    private func close() {
        dismissTask?.cancel()
        dismissTask = nil
        hideHUD()
    }

    /// The buttons for a recognition status: retry where the failure is shown, translate where the text is shown.
    private func statusActions(for status: OCRStatus) -> [HUDAction] {
        let lang = coordinator.settings.appLanguage
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }
        let coordinator = self.coordinator
        var actions: [HUDAction] = []

        func addRetry() {
            guard coordinator.canRetryLast else { return }
            actions.append(HUDAction(id: "retry", title: t("重试", "Retry"), prominent: true) { coordinator.retryLast() })
        }
        func addRecapture() {
            guard coordinator.lastInputWasCapture else { return }
            actions.append(HUDAction(id: "recapture", title: t("重新截图", "Capture Again"), prominent: actions.isEmpty) {
                coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false)
            })
        }
        func addTranslate(_ item: OCRHistoryItem) {
            guard !coordinator.settings.autoTranslateScreenshot, item.translatedText == nil else { return }
            actions.append(HUDAction(id: "translate", title: t("翻译", "Translate")) {
                coordinator.translateHistoryItem(id: item.id, overwriteClipboardIfConfigured: true, origin: .hud)
            })
        }

        switch status {
        case .completedVision:
            guard let latest = coordinator.latestItem else { break }
            actions.append(HUDAction(id: "refine", title: t("精识别", "Refine")) { coordinator.reprocessWithMLX(itemID: latest.id) })
            addTranslate(latest)
        case .completedMLX(_, _, let isMarkdown, let overwritten, _):
            guard let latest = coordinator.latestItem else { break }
            if !overwritten {
                actions.append(HUDAction(id: "copy", title: isMarkdown ? t("复制 MD", "Copy MD") : t("复制", "Copy"), prominent: true) {
                    coordinator.copy(itemID: latest.id, format: isMarkdown ? .markdown : .plainText)
                })
            } else if isMarkdown {
                actions.append(HUDAction(id: "plain", title: t("纯文本", "Plain")) { coordinator.copy(itemID: latest.id, format: .plainText) })
            }
            addTranslate(latest)
        case .fallbackVision:
            addRetry()
            if let latest = coordinator.latestItem { addTranslate(latest) }
        case .emptyCapture:
            addRecapture()
        case .error:
            addRetry()
            addRecapture()
        default:
            break
        }
        return actions
    }

    private func showHUD(autoDismissAfter delay: Duration?) {
        let panel = ensurePanel()
        if let hostingView {
            hostingView.rootView = makeHUDView()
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
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 112),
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

        let hosting = NSHostingView(rootView: makeHUDView())
        hosting.frame = newPanel.contentView?.bounds ?? .zero
        hosting.autoresizingMask = [.width, .height]
        newPanel.contentView = hosting

        self.hostingView = hosting
        self.panel = newPanel
        return newPanel
    }

    private func makeHUDView() -> HUDView {
        HUDView(
            status: shownStatus,
            notice: notice,
            actions: notice?.actions ?? statusActions(for: shownStatus),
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
                self?.close()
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
