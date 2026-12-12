import AppKit
import SwiftUI

@MainActor
public final class ColorPickedHUDController {
    private let service: ScreenColorPickerService
    private let settings: AppSettings
    private var panel: NSPanel?
    private var hostingView: NSHostingView<ColorPickedHUDToastView>?
    private var dismissTask: Task<Void, Never>?
    private var isHovered = false
    private var copiedBadge: String?

    public init(service: ScreenColorPickerService, settings: AppSettings) {
        self.service = service
        self.settings = settings
    }

    public func show(color: PickedColor, activeFormat: ColorCopyFormat, autoDismissAfter delay: Duration = .seconds(3.6)) {
        copiedBadge = nil
        let panel = ensurePanel(color: color, format: activeFormat)
        hostingView?.rootView = makeToastView(color: color, format: activeFormat)
        positionPanelAtTopCenter(panel)

        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                panel.animator().alphaValue = 1
            }
        }
        scheduleDismiss(after: delay)
    }

    private func hideHUD() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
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

    private func ensurePanel(color: PickedColor, format: ColorCopyFormat) -> NSPanel {
        if let panel { return panel }

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 112),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isReleasedWhenClosed = false
        newPanel.level = .floating
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.isMovableByWindowBackground = true

        let hosting = NSHostingView(rootView: makeToastView(color: color, format: format))
        hosting.frame = newPanel.contentView?.bounds ?? .zero
        hosting.autoresizingMask = [.width, .height]
        newPanel.contentView = hosting

        self.hostingView = hosting
        self.panel = newPanel
        return newPanel
    }

    private func makeToastView(color: PickedColor, format: ColorCopyFormat) -> ColorPickedHUDToastView {
        ColorPickedHUDToastView(
            color: color,
            activeFormat: format,
            copiedFormatBadge: copiedBadge,
            lang: settings.appLanguage,
            onCopyFormat: { [weak self] chosenFormat in
                guard let self else { return }
                self.service.copy(color, format: chosenFormat, playSound: self.settings.playSound)
                self.copiedBadge = chosenFormat.shortBadge
                self.hostingView?.rootView = self.makeToastView(color: color, format: chosenFormat)
                self.scheduleDismiss(after: .seconds(3.2))
            },
            onHoverChanged: { [weak self] hovering in
                guard let self else { return }
                self.isHovered = hovering
                if hovering {
                    self.dismissTask?.cancel()
                } else {
                    self.scheduleDismiss(after: .seconds(2.2))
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
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(width: 448, height: 108)
        let originX = visible.midX - size.width / 2
        let originY = visible.maxY - size.height - 14
        panel.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: size), display: true)
    }
}

private struct ColorPickedHUDToastView: View {
    let color: PickedColor
    let activeFormat: ColorCopyFormat
    let copiedFormatBadge: String?
    let lang: AppLanguage
    let onCopyFormat: (ColorCopyFormat) -> Void
    let onHoverChanged: (Bool) -> Void
    let onClose: () -> Void

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(color.swiftUIColor)
                    .frame(width: 42, height: 42)
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.45), lineWidth: 1.5)
                    }
                    .shadow(color: color.swiftUIColor.opacity(0.4), radius: 6, y: 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(color.formatted(as: activeFormat))
                            .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                        Text(copiedFormatBadge.map { t("已复制 \($0) ✓", "Copied \($0) ✓") } ?? t("已复制到剪贴板 ✓", "Copied ✓"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.16), in: Capsule())
                    }

                    Text("\(color.rgbString)  ·  \(color.hslString)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        ForEach(ColorCopyFormat.allCases) { fmt in
                            Button(fmt.shortBadge) {
                                onCopyFormat(fmt)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .tint(fmt == activeFormat ? .accentColor : .secondary)
                        }
                    }
                }

                Spacer(minLength: 4)

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(width: 432)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .padding(8)
        .onHover { hovering in
            onHoverChanged(hovering)
        }
    }
}
