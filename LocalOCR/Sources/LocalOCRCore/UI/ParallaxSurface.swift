import AppKit
import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
public final class ParallaxHoverStore {
    public var activeID: String?
    public var normX: Double = 0
    public var normY: Double = 0

    public init() {}

    public func update(id: String, point: CGPoint, size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        let nx = max(-1.0, min(1.0, (point.x / size.width) * 2.0 - 1.0))
        let ny = max(-1.0, min(1.0, (point.y / size.height) * 2.0 - 1.0))
        activeID = id
        normX = nx
        normY = ny
    }

    public func clear(id: String) {
        if activeID == id {
            activeID = nil
            normX = 0
            normY = 0
        }
    }
}

/// Passive AppKit `NSTrackingArea` overlay that reports continuous pointer movement even inside
/// non-activating `NSPanel` popovers and across child buttons without intercepting clicks or drags.
private struct ParallaxMouseTracker: NSViewRepresentable {
    let isEnabled: Bool
    let onMove: (CGPoint, CGSize) -> Void
    let onExit: () -> Void

    func makeNSView(context: Context) -> ParallaxTrackingNSView {
        let view = ParallaxTrackingNSView()
        view.isTrackingEnabled = isEnabled
        view.onMove = onMove
        view.onExit = onExit
        return view
    }

    func updateNSView(_ nsView: ParallaxTrackingNSView, context: Context) {
        nsView.isTrackingEnabled = isEnabled
        nsView.onMove = onMove
        nsView.onExit = onExit
        if !isEnabled {
            nsView.forceExitIfNeeded()
        }
    }
}

private final class ParallaxTrackingNSView: NSView {
    var isTrackingEnabled: Bool = true
    var onMove: ((CGPoint, CGSize) -> Void)?
    var onExit: (() -> Void)?
    private var trackingArea: NSTrackingArea?
    private var isInside = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard isTrackingEnabled else { return }
        isInside = true
        emitPoint(for: event)
    }

    override func mouseMoved(with event: NSEvent) {
        guard isTrackingEnabled else { return }
        isInside = true
        emitPoint(for: event)
    }

    override func mouseExited(with event: NSEvent) {
        isInside = false
        onExit?()
    }

    func forceExitIfNeeded() {
        if isInside {
            isInside = false
            onExit?()
        }
    }

    private func emitPoint(for event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let sz = bounds.size
        guard sz.width > 1, sz.height > 1 else { return }
        let swiftUIPoint = CGPoint(x: local.x, y: sz.height - local.y)
        onMove?(swiftUIPoint, sz)
    }
}

public struct AppleTVParallaxButton<Content: View>: View {
    public let id: String
    public let store: ParallaxHoverStore
    public let maxTiltDegrees: Double
    public let maxOffset: CGFloat
    public let cornerRadius: CGFloat
    public let accentGlow: Color
    public let isEnabled: Bool
    public let action: () -> Void
    @ViewBuilder public let content: (_ parallaxOffset: CGSize, _ isHovered: Bool) -> Content

    public init(
        id: String,
        store: ParallaxHoverStore,
        maxTiltDegrees: Double = 9.0,
        maxOffset: CGFloat = 7.0,
        cornerRadius: CGFloat = 16,
        accentGlow: Color = .accentColor,
        isEnabled: Bool = true,
        action: @escaping () -> Void,
        @ViewBuilder content: @escaping (_ parallaxOffset: CGSize, _ isHovered: Bool) -> Content
    ) {
        self.id = id
        self.store = store
        self.maxTiltDegrees = maxTiltDegrees
        self.maxOffset = maxOffset
        self.cornerRadius = cornerRadius
        self.accentGlow = accentGlow
        self.isEnabled = isEnabled
        self.action = action
        self.content = content
    }

    private var isHovered: Bool {
        store.activeID == id && isEnabled
    }

    private var nx: Double {
        isHovered ? store.normX : 0
    }

    private var ny: Double {
        isHovered ? store.normY : 0
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let innerParallax = CGSize(width: nx * maxOffset * 0.78, height: ny * maxOffset * 0.78)
        let tiltMagnitude = isHovered ? maxTiltDegrees * min(1.0, hypot(nx, ny)) : 0

        Button(action: action) {
            content(innerParallax, isHovered)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(shape)
                .overlay {
                    if isHovered {
                        RadialGradient(
                            colors: [
                                Color.white.opacity(0.28),
                                accentGlow.opacity(0.11),
                                Color.clear,
                            ],
                            center: UnitPoint(x: 0.5 + nx * 0.38, y: 0.5 + ny * 0.38),
                            startRadius: 2,
                            endRadius: 210
                        )
                        .clipShape(shape)
                        .allowsHitTesting(false)
                    }
                }
                .overlay {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isHovered ? 0.50 : 0.14),
                                    Color.white.opacity(isHovered ? 0.18 : 0.06),
                                ],
                                startPoint: UnitPoint(x: 0.5 - nx * 0.5, y: 0.5 - ny * 0.5),
                                endPoint: UnitPoint(x: 0.5 + nx * 0.5, y: 0.5 + ny * 0.5)
                            ),
                            lineWidth: isHovered ? 1.15 : 0.85
                        )
                        .allowsHitTesting(false)
                }
                .overlay {
                    ParallaxMouseTracker(
                        isEnabled: isEnabled,
                        onMove: { pt, sz in store.update(id: id, point: pt, size: sz) },
                        onExit: { store.clear(id: id) }
                    )
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .offset(x: nx * maxOffset * 0.34, y: ny * maxOffset * 0.34)
        .rotation3DEffect(
            .degrees(tiltMagnitude),
            axis: (x: -ny, y: nx, z: 0),
            perspective: 0.46
        )
        .scaleEffect(isHovered ? 1.045 : 1.0)
        .shadow(
            color: isHovered ? accentGlow.opacity(0.24) : Color.black.opacity(0.12),
            radius: isHovered ? 14 : 2,
            y: isHovered ? 6 : 1
        )
        .zIndex(isHovered ? 50 : 1)
        .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.72), value: isHovered)
        .animation(.interactiveSpring(response: 0.12, dampingFraction: 0.80), value: nx)
        .animation(.interactiveSpring(response: 0.12, dampingFraction: 0.80), value: ny)
    }
}

/// Non-button Apple TV 3D parallax container for expanded tiles & hub cards containing independent controls.
public struct AppleTVParallaxSurface<Content: View>: View {
    public let id: String
    public let store: ParallaxHoverStore
    public let maxTiltDegrees: Double
    public let maxOffset: CGFloat
    public let cornerRadius: CGFloat
    public let accentGlow: Color
    public let isEnabled: Bool
    @ViewBuilder public let content: (_ parallaxOffset: CGSize, _ isHovered: Bool) -> Content

    public init(
        id: String,
        store: ParallaxHoverStore,
        maxTiltDegrees: Double = 6.5,
        maxOffset: CGFloat = 5.5,
        cornerRadius: CGFloat = 16,
        accentGlow: Color = .accentColor,
        isEnabled: Bool = true,
        @ViewBuilder content: @escaping (_ parallaxOffset: CGSize, _ isHovered: Bool) -> Content
    ) {
        self.id = id
        self.store = store
        self.maxTiltDegrees = maxTiltDegrees
        self.maxOffset = maxOffset
        self.cornerRadius = cornerRadius
        self.accentGlow = accentGlow
        self.isEnabled = isEnabled
        self.content = content
    }

    private var isHovered: Bool {
        store.activeID == id && isEnabled
    }

    private var nx: Double {
        isHovered ? store.normX : 0
    }

    private var ny: Double {
        isHovered ? store.normY : 0
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let innerParallax = CGSize(width: nx * maxOffset * 0.70, height: ny * maxOffset * 0.70)
        let tiltMagnitude = isHovered ? maxTiltDegrees * min(1.0, hypot(nx, ny)) : 0

        content(innerParallax, isHovered)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(shape)
            .overlay {
                if isHovered {
                    RadialGradient(
                        colors: [
                            Color.white.opacity(0.22),
                            accentGlow.opacity(0.09),
                            Color.clear,
                        ],
                        center: UnitPoint(x: 0.5 + nx * 0.36, y: 0.5 + ny * 0.36),
                        startRadius: 2,
                        endRadius: 220
                    )
                    .clipShape(shape)
                    .allowsHitTesting(false)
                }
            }
            .overlay {
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isHovered ? 0.42 : 0.14),
                                Color.white.opacity(isHovered ? 0.15 : 0.06),
                            ],
                            startPoint: UnitPoint(x: 0.5 - nx * 0.5, y: 0.5 - ny * 0.5),
                            endPoint: UnitPoint(x: 0.5 + nx * 0.5, y: 0.5 + ny * 0.5)
                        ),
                        lineWidth: isHovered ? 1.1 : 0.85
                    )
                    .allowsHitTesting(false)
            }
            .overlay {
                ParallaxMouseTracker(
                    isEnabled: isEnabled,
                    onMove: { pt, sz in store.update(id: id, point: pt, size: sz) },
                    onExit: { store.clear(id: id) }
                )
            }
            .offset(x: nx * maxOffset * 0.30, y: ny * maxOffset * 0.30)
            .rotation3DEffect(
                .degrees(tiltMagnitude),
                axis: (x: -ny, y: nx, z: 0),
                perspective: 0.50
            )
            .scaleEffect(isHovered ? 1.022 : 1.0)
            .shadow(
                color: isHovered ? accentGlow.opacity(0.20) : Color.black.opacity(0.10),
                radius: isHovered ? 12 : 2,
                y: isHovered ? 5 : 1
            )
            .zIndex(isHovered ? 50 : 1)
            .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.72), value: isHovered)
            .animation(.interactiveSpring(response: 0.12, dampingFraction: 0.80), value: nx)
            .animation(.interactiveSpring(response: 0.12, dampingFraction: 0.80), value: ny)
    }
}
