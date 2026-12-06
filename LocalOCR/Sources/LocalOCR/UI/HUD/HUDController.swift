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
    private var overrideTitle: String?
    private var overridePreview: String?

    init(coordinator: OCRCoordinator) {
        self.coordinator = coordinator
    }

    func handleStatusChange(_ status: OCRStatus) {
        overrideTitle = nil
        overridePreview = nil
        switch status {
        case .idle, .capturing:
            dismissTask?.cancel()
            hideHUD()
        case .analyzingVision:
            // Show subtle processing toast if analyzing runs long; otherwise Vision completes instantly
            break
        case .visionCopiedRefiningMLX:
            dismissTask?.cancel()
            showHUD(autoDismissAfter: nil)
        case .completedVision:
            showHUD(autoDismissAfter: .seconds(2.8))
        case .completedMLX:
            showHUD(autoDismissAfter: .seconds(3.6))
        case .fallbackVision:
            showHUD(autoDismissAfter: .seconds(3.2))
        case .emptyCapture:
            showHUD(autoDismissAfter: .seconds(1.8))
        case .error:
            showHUD(autoDismissAfter: .seconds(3.2))
        }
    }

    func showClipboardTranslationNotice(preview: String) {
        let lang = coordinator.settings.appLanguage
        overrideTitle = L10n.t("译文已写入剪贴板 · \(coordinator.settings.translationEngine.localizedShortLabel(lang))", "Translation copied · \(coordinator.settings.translationEngine.localizedShortLabel(lang))", lang)
        let compact = preview.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        overridePreview = compact.count <= 120 ? compact : String(compact.prefix(120)) + "…"
        showHUD(autoDismissAfter: .seconds(3.4))
    }

    private func showHUD(autoDismissAfter delay: Duration?) {
        let panel = ensurePanel()
        if let hostingView {
            hostingView.rootView = makeHUDView()
        }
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
            coordinator: coordinator,
            overrideTitle: overrideTitle,
            overridePreview: overridePreview,
            onHoverChanged: { [weak self] hovering in
                guard let self else { return }
                self.isHovered = hovering
                if hovering {
                    self.dismissTask?.cancel()
                } else {
                    self.scheduleDismiss(after: .seconds(1.6))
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
