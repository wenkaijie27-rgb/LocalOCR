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
        maxTiltDegrees: Double = 6.0,
        maxOffset: CGFloat = 6.0,
        cornerRadius: CGFloat = 20,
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
        let innerParallax = CGSize(width: nx * maxOffset * 0.72, height: ny * maxOffset * 0.72)

        Button(action: action) {
            content(innerParallax, isHovered)
                .background {
                    GeometryReader { geo in
                        Color.clear
                            .onContinuousHover(coordinateSpace: .local) { phase in
                                switch phase {
                                case .active(let loc):
                                    if isEnabled {
                                        store.update(id: id, point: loc, size: geo.size)
                                    }
                                case .ended:
                                    store.clear(id: id)
                                }
                            }
                    }
                }
                .overlay {
                    if isHovered {
                        RadialGradient(
                            colors: [
                                Color.white.opacity(0.22),
                                accentGlow.opacity(0.08),
                                Color.clear,
                            ],
                            center: UnitPoint(x: 0.5 + nx * 0.35, y: 0.5 + ny * 0.35),
                            startRadius: 4,
                            endRadius: 220
                        )
                        .clipShape(shape)
                        .allowsHitTesting(false)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .offset(x: nx * maxOffset * 0.35, y: ny * maxOffset * 0.35)
        .rotation3DEffect(
            .degrees(isHovered ? maxTiltDegrees * hypot(nx, ny) * 0.75 : 0),
            axis: (x: -ny, y: nx, z: 0),
            perspective: 0.55
        )
        .scaleEffect(isHovered ? 1.018 : 1.0)
        .shadow(
            color: isHovered ? accentGlow.opacity(0.24) : Color.black.opacity(0.12),
            radius: isHovered ? 16 : 6,
            x: -nx * 5,
            y: isHovered ? 6 - ny * 4 : 2
        )
        .animation(.interactiveSpring(response: 0.24, dampingFraction: 0.72), value: isHovered)
        .animation(.interactiveSpring(response: 0.16, dampingFraction: 0.78), value: nx)
        .animation(.interactiveSpring(response: 0.16, dampingFraction: 0.78), value: ny)
        .onHover { hovering in
            if hovering && isEnabled {
                NSCursor.pointingHand.push()
            } else {
                store.clear(id: id)
                NSCursor.pop()
            }
        }
    }
}
