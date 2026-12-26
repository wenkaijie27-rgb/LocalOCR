import AppKit
import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
public final class ParallaxTileState {
    public var isHovered: Bool = false
    public var normX: Double = 0
    public var normY: Double = 0

    public init() {}

    func reset() {
        if isHovered || normX != 0 || normY != 0 {
            isHovered = false
            normX = 0
            normY = 0
        }
    }
}

@MainActor
@Observable
public final class ParallaxHoverStore {
    public var hoverStyle: ButtonHoverStyle = .appleTVParallax {
        didSet {
            if hoverStyle == .none {
                clearAll()
            }
        }
    }
    public private(set) var activeID: String?
    private var tileStates: [String: ParallaxTileState] = [:]

    public init(hoverStyle: ButtonHoverStyle = .appleTVParallax) {
        self.hoverStyle = hoverStyle
    }

    public var normX: Double {
        guard let activeID else { return 0 }
        return tileStates[activeID]?.normX ?? 0
    }

    public var normY: Double {
        guard let activeID else { return 0 }
        return tileStates[activeID]?.normY ?? 0
    }

    public func state(for id: String) -> ParallaxTileState {
        if let existing = tileStates[id] {
            return existing
        }
        let created = ParallaxTileState()
        tileStates[id] = created
        return created
    }

    public func update(id: String, point: CGPoint, size: CGSize) {
        guard hoverStyle != .none else {
            clearAll()
            return
        }
        guard size.width > 1, size.height > 1 else { return }
        let nx = max(-1.0, min(1.0, (point.x / size.width) * 2.0 - 1.0))
        let ny = max(-1.0, min(1.0, (point.y / size.height) * 2.0 - 1.0))

        if let prevID = activeID, prevID != id {
            tileStates[prevID]?.reset()
        }
        activeID = id

        let tile = state(for: id)
        if !tile.isHovered { tile.isHovered = true }
        if hoverStyle == .appleTVParallax {
            if abs(tile.normX - nx) > 0.002 { tile.normX = nx }
            if abs(tile.normY - ny) > 0.002 { tile.normY = ny }
        } else {
            tile.normX = 0
            tile.normY = 0
        }
    }

    public func clear(id: String) {
        tileStates[id]?.reset()
        if activeID == id {
            activeID = nil
        }
    }

    public func clearAll() {
        for tile in tileStates.values {
            tile.reset()
        }
        activeID = nil
    }
}

// MARK: - Window-Level Hover Reset Guard

@MainActor
private final class ParallaxWindowGuard {
    private static var guards: [ObjectIdentifier: ParallaxWindowGuard] = [:]

    private weak var window: NSWindow?
    private let windowKey: ObjectIdentifier
    private var views = NSHashTable<ParallaxTrackingNSView>.weakObjects()
    private weak var activeView: ParallaxTrackingNSView?
    private var eventMonitor: Any?
    private var observers: [NSObjectProtocol] = []

    static func guardForWindow(_ window: NSWindow) -> ParallaxWindowGuard {
        let key = ObjectIdentifier(window)
        if let existing = guards[key] {
            return existing
        }
        let created = ParallaxWindowGuard(window: window, windowKey: key)
        guards[key] = created
        return created
    }

    private init(window: NSWindow, windowKey: ObjectIdentifier) {
        self.window = window
        self.windowKey = windowKey

        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .scrollWheel]
        ) { [weak self] event in
            self?.verifyTrackedViews(for: event)
            return event
        }

        let nc = NotificationCenter.default
        observers.append(
            nc.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.forceExitAllViews()
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.forceExitAllViews()
                    self?.teardown()
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.forceExitAllViews()
                }
            }
        )
    }

    func register(_ view: ParallaxTrackingNSView) {
        views.add(view)
    }

    func unregister(_ view: ParallaxTrackingNSView) {
        if activeView === view {
            activeView = nil
        }
        views.remove(view)
        if views.allObjects.isEmpty {
            teardown()
        }
    }

    func markActive(_ view: ParallaxTrackingNSView) {
        if let prev = activeView, prev !== view {
            prev.forceExitIfNeeded()
        }
        activeView = view
    }

    func clearActive(_ view: ParallaxTrackingNSView) {
        if activeView === view {
            activeView = nil
        }
    }

    private func verifyTrackedViews(for event: NSEvent) {
        guard let window else {
            teardown()
            return
        }
        guard event.window === window else { return }
        guard let active = activeView else { return }
        active.verifyPointer(windowLocation: event.locationInWindow)
    }

    private func forceExitAllViews() {
        if let active = activeView {
            activeView = nil
            active.forceExitIfNeeded()
        }
        for view in views.allObjects {
            view.forceExitIfNeeded()
        }
    }

    private func teardown() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        let nc = NotificationCenter.default
        for token in observers {
            nc.removeObserver(token)
        }
        observers.removeAll()
        Self.guards.removeValue(forKey: windowKey)
    }
}

/// Passive AppKit `NSTrackingArea` overlay that reports pointer coordinates in untransformed window bounds
/// without ever intercepting clicks or drags.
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
    private static let minEmitInterval: CFTimeInterval = 1.0 / 120.0

    var isTrackingEnabled: Bool = true
    var onMove: ((CGPoint, CGSize) -> Void)?
    var onExit: (() -> Void)?
    private var trackingArea: NSTrackingArea?
    private weak var registeredGuard: ParallaxWindowGuard?
    private var isInside = false
    private var lastEmitTimestamp: CFTimeInterval = 0

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registeredGuard?.unregister(self)
        registeredGuard = nil
        forceExitIfNeeded()

        if let window {
            let guardObj = ParallaxWindowGuard.guardForWindow(window)
            guardObj.register(self)
            registeredGuard = guardObj
        } else if let existing = trackingArea {
            removeTrackingArea(existing)
            trackingArea = nil
        }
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
        registeredGuard?.markActive(self)
        emitPoint(for: event, force: true)
    }

    override func mouseMoved(with event: NSEvent) {
        guard isTrackingEnabled else { return }
        isInside = true
        registeredGuard?.markActive(self)
        emitPoint(for: event, force: false)
    }

    override func mouseExited(with event: NSEvent) {
        forceExitIfNeeded()
    }

    func verifyPointer(windowLocation: NSPoint) {
        guard isInside else { return }
        guard isTrackingEnabled, !isHiddenOrHasHiddenAncestor, bounds.width > 1, bounds.height > 1 else {
            forceExitIfNeeded()
            return
        }
        let local = convert(windowLocation, from: nil)
        if !bounds.insetBy(dx: -1.0, dy: -1.0).contains(local) {
            forceExitIfNeeded()
        }
    }

    func forceExitIfNeeded() {
        lastEmitTimestamp = 0
        if isInside {
            isInside = false
            registeredGuard?.clearActive(self)
            onExit?()
        }
    }

    private func emitPoint(for event: NSEvent, force: Bool) {
        if !force {
            let now = CACurrentMediaTime()
            if now - lastEmitTimestamp < Self.minEmitInterval {
                return
            }
        }
        let local = convert(event.locationInWindow, from: nil)
        let sz = bounds.size
        guard sz.width > 1, sz.height > 1 else { return }
        if !bounds.insetBy(dx: -1.0, dy: -1.0).contains(local) {
            forceExitIfNeeded()
            return
        }
        lastEmitTimestamp = CACurrentMediaTime()
        let swiftUIPoint = CGPoint(x: local.x, y: sz.height - local.y)
        onMove?(swiftUIPoint, sz)
    }
}

public struct AppleTVParallaxButton<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    public var body: some View {
        let effectiveStyle: ButtonHoverStyle = (reduceMotion && store.hoverStyle == .appleTVParallax) ? .glassHighlight : store.hoverStyle
        let tile = store.state(for: id)
        let isHovered = tile.isHovered && isEnabled && effectiveStyle != .none
        let isParallax = effectiveStyle == .appleTVParallax && isHovered
        let isGlassHighlight = effectiveStyle == .glassHighlight && isHovered
        let nx = isParallax ? tile.normX : 0
        let ny = isParallax ? tile.normY : 0

        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let innerParallax = CGSize(width: nx * maxOffset * 0.78, height: ny * maxOffset * 0.78)
        let tiltMagnitude = isParallax ? maxTiltDegrees * min(1.0, hypot(nx, ny)) : 0
        let isDark = colorScheme == .dark
        let restingBorder = isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)

        Button {
            if isEnabled { action() }
        } label: {
            content(innerParallax, isHovered)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(shape)
                .overlay {
                    if isParallax {
                        RadialGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.28 : 0.45),
                                accentGlow.opacity(0.12),
                                Color.clear,
                            ],
                            center: UnitPoint(x: 0.5 + nx * 0.38, y: 0.5 + ny * 0.38),
                            startRadius: 2,
                            endRadius: 210
                        )
                        .clipShape(shape)
                        .allowsHitTesting(false)
                    } else if isGlassHighlight {
                        shape
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isDark ? 0.14 : 0.32),
                                        accentGlow.opacity(isDark ? 0.08 : 0.06),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    isHovered
                                        ? (isDark ? Color.white.opacity(isParallax ? 0.52 : 0.42) : accentGlow.opacity(0.55))
                                        : restingBorder,
                                    isHovered
                                        ? (isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.14))
                                        : (isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05)),
                                ],
                                startPoint: UnitPoint(x: 0.5 - nx * 0.5, y: 0.5 - ny * 0.5),
                                endPoint: UnitPoint(x: 0.5 + nx * 0.5, y: 0.5 + ny * 0.5)
                            ),
                            lineWidth: isHovered ? 1.15 : 0.85
                        )
                        .allowsHitTesting(false)
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(isEnabled)
        .offset(x: nx * maxOffset * 0.34, y: ny * maxOffset * 0.34)
        .rotation3DEffect(
            .degrees(tiltMagnitude),
            axis: (x: -ny, y: nx, z: 0),
            perspective: 0.46
        )
        .scaleEffect(isParallax ? 1.042 : 1.0)
        .shadow(
            color: isParallax
                ? accentGlow.opacity(isDark ? 0.24 : 0.20)
                : (isGlassHighlight ? accentGlow.opacity(0.14) : Color.black.opacity(isDark ? 0.12 : 0.05)),
            radius: isParallax ? 14 : (isGlassHighlight ? 6 : 2),
            y: isParallax ? 6 : (isGlassHighlight ? 2 : 1)
        )
        .overlay {
            ParallaxMouseTracker(
                isEnabled: isEnabled && effectiveStyle != .none,
                onMove: { pt, sz in store.update(id: id, point: pt, size: sz) },
                onExit: { store.clear(id: id) }
            )
        }
        .zIndex(isHovered ? 50 : 1)
        .animation(effectiveStyle == .none ? nil : .interactiveSpring(response: 0.20, dampingFraction: 0.76), value: isHovered)
        .animation(effectiveStyle == .appleTVParallax ? .interactiveSpring(response: 0.10, dampingFraction: 0.82) : nil, value: nx)
        .animation(effectiveStyle == .appleTVParallax ? .interactiveSpring(response: 0.10, dampingFraction: 0.82) : nil, value: ny)
    }
}

/// Non-button 3D parallax & glass highlight container for expanded tiles and hub cards.
public struct AppleTVParallaxSurface<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    public var body: some View {
        let effectiveStyle: ButtonHoverStyle = (reduceMotion && store.hoverStyle == .appleTVParallax) ? .glassHighlight : store.hoverStyle
        let tile = store.state(for: id)
        let isHovered = tile.isHovered && isEnabled && effectiveStyle != .none
        let isParallax = effectiveStyle == .appleTVParallax && isHovered
        let isGlassHighlight = effectiveStyle == .glassHighlight && isHovered
        let nx = isParallax ? tile.normX : 0
        let ny = isParallax ? tile.normY : 0

        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let innerParallax = CGSize(width: nx * maxOffset * 0.70, height: ny * maxOffset * 0.70)
        let tiltMagnitude = isParallax ? maxTiltDegrees * min(1.0, hypot(nx, ny)) : 0
        let isDark = colorScheme == .dark
        let restingBorder = isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)

        content(innerParallax, isHovered)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(shape)
            .overlay {
                if isParallax {
                    RadialGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.22 : 0.38),
                            accentGlow.opacity(0.09),
                            Color.clear,
                        ],
                        center: UnitPoint(x: 0.5 + nx * 0.36, y: 0.5 + ny * 0.36),
                        startRadius: 2,
                        endRadius: 220
                    )
                    .clipShape(shape)
                    .allowsHitTesting(false)
                } else if isGlassHighlight {
                    shape
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDark ? 0.11 : 0.28),
                                    accentGlow.opacity(0.06),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                isHovered
                                    ? (isDark ? Color.white.opacity(isParallax ? 0.44 : 0.36) : accentGlow.opacity(0.48))
                                    : restingBorder,
                                isHovered
                                    ? (isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12))
                                    : (isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05)),
                            ],
                            startPoint: UnitPoint(x: 0.5 - nx * 0.5, y: 0.5 - ny * 0.5),
                            endPoint: UnitPoint(x: 0.5 + nx * 0.5, y: 0.5 + ny * 0.5)
                        ),
                        lineWidth: isHovered ? 1.1 : 0.85
                    )
                    .allowsHitTesting(false)
            }
            .offset(x: nx * maxOffset * 0.30, y: ny * maxOffset * 0.30)
            .rotation3DEffect(
                .degrees(tiltMagnitude),
                axis: (x: -ny, y: nx, z: 0),
                perspective: 0.50
            )
            .scaleEffect(isParallax ? 1.022 : 1.0)
            .shadow(
                color: isParallax
                    ? accentGlow.opacity(isDark ? 0.20 : 0.16)
                    : (isGlassHighlight ? accentGlow.opacity(0.12) : Color.black.opacity(isDark ? 0.10 : 0.04)),
                radius: isParallax ? 12 : (isGlassHighlight ? 5 : 2),
                y: isParallax ? 5 : (isGlassHighlight ? 2 : 1)
            )
            .overlay {
                ParallaxMouseTracker(
                    isEnabled: isEnabled && effectiveStyle != .none,
                    onMove: { pt, sz in store.update(id: id, point: pt, size: sz) },
                    onExit: { store.clear(id: id) }
                )
            }
            .zIndex(isHovered ? 50 : 1)
            .animation(effectiveStyle == .none ? nil : .interactiveSpring(response: 0.20, dampingFraction: 0.76), value: isHovered)
            .animation(effectiveStyle == .appleTVParallax ? .interactiveSpring(response: 0.10, dampingFraction: 0.82) : nil, value: nx)
            .animation(effectiveStyle == .appleTVParallax ? .interactiveSpring(response: 0.10, dampingFraction: 0.82) : nil, value: ny)
    }
}
