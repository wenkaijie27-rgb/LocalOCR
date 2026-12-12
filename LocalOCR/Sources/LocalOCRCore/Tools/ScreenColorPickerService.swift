import AppKit
import CoreGraphics
import Foundation
import Observation
@preconcurrency import ScreenCaptureKit
import SwiftUI

public enum ColorCopyFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case hex
    case rgb
    case hsl
    case swiftUI

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .hex: "HEX (#RRGGBB)"
        case .rgb: "RGB (r, g, b)"
        case .hsl: "HSL (h, s%, l%)"
        case .swiftUI: "SwiftUI Color"
        }
    }

    public var shortBadge: String {
        switch self {
        case .hex: "HEX"
        case .rgb: "RGB"
        case .hsl: "HSL"
        case .swiftUI: "SwiftUI"
        }
    }
}

public struct PickedColor: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public let red: Int
    public let green: Int
    public let blue: Int
    public let alpha: Double
    public let colorSpaceName: String
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        red: Int,
        green: Int,
        blue: Int,
        alpha: Double = 1.0,
        colorSpaceName: String = "sRGB",
        timestamp: Date = Date()
    ) {
        self.id = id
        self.red = max(0, min(255, red))
        self.green = max(0, min(255, green))
        self.blue = max(0, min(255, blue))
        self.alpha = max(0.0, min(1.0, alpha))
        self.colorSpaceName = colorSpaceName
        self.timestamp = timestamp
    }

    public static func from(nsColor: NSColor) -> PickedColor? {
        guard let srgb = nsColor.usingColorSpace(.sRGB) else { return nil }
        let r = Int((srgb.redComponent * 255.0).rounded())
        let g = Int((srgb.greenComponent * 255.0).rounded())
        let b = Int((srgb.blueComponent * 255.0).rounded())
        return PickedColor(
            red: r,
            green: g,
            blue: b,
            alpha: Double(srgb.alphaComponent),
            colorSpaceName: nsColor.colorSpace.localizedName ?? "sRGB"
        )
    }

    public var hexString: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }

    public var rgbString: String {
        "rgb(\(red), \(green), \(blue))"
    }

    public var hslComponents: (h: Int, s: Int, l: Int) {
        let r = Double(red) / 255.0
        let g = Double(green) / 255.0
        let b = Double(blue) / 255.0
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0

        var h = 0.0
        var s = 0.0
        if delta > 0.0001 {
            s = delta / (1.0 - abs(2.0 * l - 1.0))
            if maxC == r {
                h = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
            } else if maxC == g {
                h = ((b - r) / delta) + 2.0
            } else {
                h = ((r - g) / delta) + 4.0
            }
            h *= 60.0
            if h < 0 { h += 360.0 }
        }
        return (
            Int(h.rounded()) % 360,
            Int((min(1.0, max(0.0, s)) * 100.0).rounded()),
            Int((min(1.0, max(0.0, l)) * 100.0).rounded())
        )
    }

    public var hslString: String {
        let c = hslComponents
        return "hsl(\(c.h), \(c.s)%, \(c.l)%)"
    }

    public var swiftUIString: String {
        String(
            format: "Color(red: %.3f, green: %.3f, blue: %.3f)",
            Double(red) / 255.0,
            Double(green) / 255.0,
            Double(blue) / 255.0
        )
    }

    public var relativeLuminance: Double {
        (0.2126 * Double(red) + 0.7152 * Double(green) + 0.0722 * Double(blue)) / 255.0
    }

    public func formatted(as format: ColorCopyFormat) -> String {
        switch format {
        case .hex: return hexString
        case .rgb: return rgbString
        case .hsl: return hslString
        case .swiftUI: return swiftUIString
        }
    }

    public var swiftUIColor: Color {
        Color(.sRGB, red: Double(red) / 255.0, green: Double(green) / 255.0, blue: Double(blue) / 255.0, opacity: alpha)
    }
}

/// Immutable O(1) pixel snapshot backing a display for zero-latency 120Hz loupe zooming & color sampling.
public struct PixelSnapshotBuffer: @unchecked Sendable {
    public let width: Int
    public let height: Int
    public let screenFrame: CGRect
    public let backingScale: CGFloat
    public let rgbaBytes: [UInt8]
    public let cgImage: CGImage

    public init?(cgImage: CGImage, screenFrame: CGRect, backingScale: CGFloat) {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0, screenFrame.width > 0, screenFrame.height > 0 else { return nil }

        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let renderedOK: Bool = bytes.withUnsafeMutableBytes { rawPtr in
            guard let base = rawPtr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: w * 4,
                      space: srgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard renderedOK else { return nil }

        self.width = w
        self.height = h
        self.screenFrame = screenFrame
        self.backingScale = max(1.0, backingScale)
        self.rgbaBytes = bytes
        self.cgImage = cgImage
    }

    public func pixelCoordinate(forScreenPoint point: CGPoint) -> (px: Int, py: Int)? {
        guard screenFrame.width > 0, screenFrame.height > 0 else { return nil }
        let relX = (point.x - screenFrame.minX) / screenFrame.width
        // AppKit Y increases upward, while top-down pixel rows have py = 0 at screenFrame.maxY.
        let relYTopDown = (screenFrame.maxY - point.y) / screenFrame.height
        let px = min(width - 1, max(0, Int((relX * Double(width)).rounded(.down))))
        let py = min(height - 1, max(0, Int((relYTopDown * Double(height)).rounded(.down))))
        return (px, py)
    }

    public func sampleColor(atScreenPoint point: CGPoint) -> PickedColor? {
        guard let (px, py) = pixelCoordinate(forScreenPoint: point) else { return nil }
        let idx = (py * width + px) * 4
        guard idx + 3 < rgbaBytes.count else { return nil }
        var r = Int(rgbaBytes[idx])
        var g = Int(rgbaBytes[idx + 1])
        var b = Int(rgbaBytes[idx + 2])
        let a = Int(rgbaBytes[idx + 3])
        if a > 0 && a < 255 {
            r = min(255, (r * 255) / a)
            g = min(255, (g * 255) / a)
            b = min(255, (b * 255) / a)
        }
        return PickedColor(red: r, green: g, blue: b, alpha: 1.0, colorSpaceName: "sRGB")
    }

    public func cropPixelGrid(aroundScreenPoint point: CGPoint, gridSize: Int) -> CGImage? {
        guard let (px, py) = pixelCoordinate(forScreenPoint: point),
              let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let n = max(3, gridSize | 1)
        let half = n / 2

        guard let ctx = CGContext(
            data: nil,
            width: n,
            height: n,
            bitsPerComponent: 8,
            bytesPerRow: n * 4,
            space: srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.setFillColor(CGColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: n, height: n))

        let desiredX0 = px - half
        let desiredY0 = py - half
        let srcX0 = max(0, desiredX0)
        let srcY0 = max(0, desiredY0)
        let srcX1 = min(width, desiredX0 + n)
        let srcY1 = min(height, desiredY0 + n)
        let cropW = srcX1 - srcX0
        let cropH = srcY1 - srcY0
        if cropW > 0, cropH > 0,
           let slice = cgImage.cropping(to: CGRect(x: srcX0, y: srcY0, width: cropW, height: cropH)) {
            let dstX = srcX0 - desiredX0
            // CoreGraphics Y=0 is bottom; top-down desiredY0 offset flips vertically.
            let dstY = (desiredY0 + n) - srcY1
            ctx.interpolationQuality = .none
            ctx.draw(slice, in: CGRect(x: dstX, y: dstY, width: cropW, height: cropH))
        }
        return ctx.makeImage()
    }
}

@MainActor
@Observable
public final class ScreenColorPickerService {
    public private(set) var isPicking = false
    public private(set) var recentColors: [PickedColor] = []

    public var latestColor: PickedColor? {
        recentColors.first
    }

    public var onColorPicked: ((PickedColor, ColorCopyFormat) -> Void)?

    @ObservationIgnored private var captureTask: Task<Void, Never>?
    @ObservationIgnored private var overlayWindows: [ColorPickerOverlayWindow] = []
    @ObservationIgnored private var loupePanel: ColorLoupePanel?
    @ObservationIgnored private var snapshots: [PixelSnapshotBuffer] = []
    @ObservationIgnored private var apertureGridSize: Int = 13
    @ObservationIgnored private var localEventMonitor: Any?
    @ObservationIgnored private var globalMouseMovedMonitor: Any?
    @ObservationIgnored private var activeSettings: AppSettings?

    public init() {}

    public func startPicking(settings: AppSettings) {
        guard !isPicking else { return }
        isPicking = true
        activeSettings = settings

        captureTask?.cancel()
        captureTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let captured = await Self.captureAllDisplaySnapshots()
            guard !Task.isCancelled, self.isPicking else { return }

            if captured.isEmpty {
                // Graceful fallback if Screen Recording permission is missing or ScreenCaptureKit fails.
                self.fallbackToSystemColorSampler(settings: settings)
                return
            }

            self.snapshots = captured
            self.presentNativePixelLoupe(lang: settings.appLanguage)
        }
    }

    public func copy(_ color: PickedColor, format: ColorCopyFormat, playSound: Bool) {
        writeToPasteboard(color.formatted(as: format))
        SoundFeedbackService.shared.play(.copyClick, enabled: playSound)
    }

    public func clearHistory() {
        recentColors.removeAll()
    }

    private func writeToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    // MARK: - Instant CoreGraphics / ScreenCaptureKit Multi-Display Snapshot

    private nonisolated static func captureAllDisplaySnapshots() async -> [PixelSnapshotBuffer] {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let bundleID = Bundle.main.bundleIdentifier
            let selfPID = ProcessInfo.processInfo.processIdentifier
            let excludedApps = content.applications.filter {
                $0.processID == selfPID || (bundleID != nil && $0.bundleIdentifier == bundleID)
            }

            let screenInfos: [(displayID: CGDirectDisplayID, frame: CGRect, scale: CGFloat)] = await MainActor.run {
                NSScreen.screens.compactMap { screen in
                    guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                        return nil
                    }
                    return (num.uint32Value, screen.frame, max(1.0, screen.backingScaleFactor))
                }
            }

            var jobs: [(SCDisplay, CGRect, CGFloat)] = []
            for info in screenInfos {
                if let scDisplay = content.displays.first(where: { $0.displayID == info.displayID }) {
                    jobs.append((scDisplay, info.frame, info.scale))
                }
            }
            if jobs.isEmpty, let firstDisplay = content.displays.first, let firstInfo = screenInfos.first {
                jobs.append((firstDisplay, firstInfo.frame, firstInfo.scale))
            }
            guard !jobs.isEmpty else { return [] }

            var results: [PixelSnapshotBuffer] = []
            for (scDisplay, frame, scale) in jobs {
                let filter = SCContentFilter(display: scDisplay, excludingApplications: excludedApps, exceptingWindows: [])
                let cfg = SCStreamConfiguration()
                cfg.width = max(64, Int((frame.width * scale).rounded()))
                cfg.height = max(64, Int((frame.height * scale).rounded()))
                cfg.showsCursor = false
                cfg.pixelFormat = kCVPixelFormatType_32BGRA
                if let cg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg),
                   let buf = PixelSnapshotBuffer(cgImage: cg, screenFrame: frame, backingScale: scale) {
                    results.append(buf)
                }
            }
            return results
        } catch {
            return []
        }
    }

    // MARK: - 120Hz Native Loupe & Cursor Overlay

    private func presentNativePixelLoupe(lang: AppLanguage) {
        teardownOverlays()

        let loupe = ColorLoupePanel(lang: lang)
        self.loupePanel = loupe

        NSApp.activate(ignoringOtherApps: true)
        for screen in NSScreen.screens {
            let win = ColorPickerOverlayWindow(
                screen: screen,
                onMouseMoved: { [weak self] globalPoint in
                    self?.updateLoupe(at: globalPoint)
                },
                onPick: { [weak self] globalPoint in
                    self?.commitPick(at: globalPoint)
                },
                onScrollDelta: { [weak self] deltaY in
                    self?.adjustAperture(deltaY: deltaY)
                },
                onCancel: { [weak self] in
                    self?.cancelNativePicker()
                }
            )
            overlayWindows.append(win)
            win.orderFrontRegardless()
        }

        let startLoc = NSEvent.mouseLocation
        if let activeWin = overlayWindows.first(where: { NSMouseInRect(startLoc, $0.frame, false) }) ?? overlayWindows.first {
            activeWin.makeKeyAndOrderFront(nil)
        }

        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved]) { [weak self] event in
            guard let self, self.isPicking else { return event }
            if event.type == .keyDown, event.keyCode == 53 {
                Task { @MainActor [weak self] in self?.cancelNativePicker() }
                return nil
            }
            if event.type == .mouseMoved {
                self.updateLoupe(at: NSEvent.mouseLocation)
            }
            return event
        }
        globalMouseMovedMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isPicking else { return }
                self.updateLoupe(at: NSEvent.mouseLocation)
            }
        }

        updateLoupe(at: startLoc)
        loupe.orderFrontRegardless()
    }

    private func updateLoupe(at globalPoint: NSPoint) {
        guard isPicking, let loupe = loupePanel else { return }
        let snap = snapshot(containing: globalPoint)
        let color = snap?.sampleColor(atScreenPoint: globalPoint)
        let gridCG = snap?.cropPixelGrid(aroundScreenPoint: globalPoint, gridSize: apertureGridSize)
        loupe.update(screenPoint: globalPoint, gridImage: gridCG, gridSize: apertureGridSize, color: color)
    }

    private func adjustAperture(deltaY: CGFloat) {
        guard isPicking else { return }
        if deltaY > 0.2 {
            apertureGridSize = max(7, apertureGridSize - 2)
        } else if deltaY < -0.2 {
            apertureGridSize = min(21, apertureGridSize + 2)
        }
        updateLoupe(at: NSEvent.mouseLocation)
    }

    private func commitPick(at globalPoint: NSPoint) {
        guard isPicking else { return }
        let picked = snapshot(containing: globalPoint)?.sampleColor(atScreenPoint: globalPoint)
        let settings = activeSettings
        finishPickerSession()

        guard let picked, let settings else { return }
        let format = settings.colorCopyFormat
        let formatted = picked.formatted(as: format)
        writeToPasteboard(formatted)
        SoundFeedbackService.shared.play(.copyClick, enabled: settings.playSound)

        recentColors.removeAll { $0.hexString == picked.hexString }
        recentColors.insert(picked, at: 0)
        if recentColors.count > 8 {
            recentColors = Array(recentColors.prefix(8))
        }
        onColorPicked?(picked, format)
    }

    private func cancelNativePicker() {
        guard isPicking else { return }
        finishPickerSession()
    }

    private func finishPickerSession() {
        isPicking = false
        activeSettings = nil
        snapshots.removeAll()
        teardownOverlays()
    }

    private func teardownOverlays() {
        if let localEventMonitor {
            NSEvent.removeMonitor(localEventMonitor)
            self.localEventMonitor = nil
        }
        if let globalMouseMovedMonitor {
            NSEvent.removeMonitor(globalMouseMovedMonitor)
            self.globalMouseMovedMonitor = nil
        }
        let wins = overlayWindows
        overlayWindows.removeAll()
        for win in wins {
            win.orderOut(nil)
            win.contentView = nil
            win.close()
        }
        if let loupe = loupePanel {
            loupePanel = nil
            loupe.orderOut(nil)
            loupe.contentView = nil
            loupe.close()
        }
    }

    private func snapshot(containing point: NSPoint) -> PixelSnapshotBuffer? {
        snapshots.first(where: { $0.screenFrame.contains(point) }) ?? snapshots.first
    }

    private func fallbackToSystemColorSampler(settings: AppSettings) {
        let sampler = NSColorSampler()
        sampler.show { [weak self] selectedNSColor in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPicking = false
                self.activeSettings = nil
                guard let selectedNSColor,
                      let picked = PickedColor.from(nsColor: selectedNSColor) else {
                    return
                }
                let format = settings.colorCopyFormat
                self.writeToPasteboard(picked.formatted(as: format))
                SoundFeedbackService.shared.play(.copyClick, enabled: settings.playSound)
                self.recentColors.removeAll { $0.hexString == picked.hexString }
                self.recentColors.insert(picked, at: 0)
                if self.recentColors.count > 8 {
                    self.recentColors = Array(self.recentColors.prefix(8))
                }
                self.onColorPicked?(picked, format)
            }
        }
    }
}

// MARK: - Transparent Event-Capture Overlay Window

@MainActor
private final class ColorPickerOverlayWindow: NSWindow {
    init(
        screen: NSScreen,
        onMouseMoved: @escaping (NSPoint) -> Void,
        onPick: @escaping (NSPoint) -> Void,
        onScrollDelta: @escaping (CGFloat) -> Void,
        onCancel: @escaping () -> Void
    ) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.isReleasedWhenClosed = false
        self.level = .screenSaver
        self.isOpaque = false
        self.backgroundColor = NSColor.black.withAlphaComponent(0.001)
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = ColorPickerOverlayNSView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            onMouseMoved: onMouseMoved,
            onPick: onPick,
            onScrollDelta: onScrollDelta,
            onCancel: onCancel
        )
        self.contentView = view
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
private final class ColorPickerOverlayNSView: NSView {
    private let onMouseMoved: (NSPoint) -> Void
    private let onPick: (NSPoint) -> Void
    private let onScrollDelta: (CGFloat) -> Void
    private let onCancel: () -> Void
    private var trackingArea: NSTrackingArea?
    private var hasFinished = false

    init(
        frame: NSRect,
        onMouseMoved: @escaping (NSPoint) -> Void,
        onPick: @escaping (NSPoint) -> Void,
        onScrollDelta: @escaping (CGFloat) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onMouseMoved = onMouseMoved
        self.onPick = onPick
        self.onScrollDelta = onScrollDelta
        self.onCancel = onCancel
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseMoved(with event: NSEvent) {
        guard !hasFinished else { return }
        onMouseMoved(NSEvent.mouseLocation)
    }

    override func scrollWheel(with event: NSEvent) {
        guard !hasFinished else { return }
        onScrollDelta(event.scrollingDeltaY)
    }

    override func mouseDown(with event: NSEvent) {
        guard !hasFinished else { return }
        hasFinished = true
        let loc = NSEvent.mouseLocation
        let pick = onPick
        Task { @MainActor in pick(loc) }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard !hasFinished else { return }
        hasFinished = true
        let cancel = onCancel
        Task { @MainActor in cancel() }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, !hasFinished {
            hasFinished = true
            let cancel = onCancel
            Task { @MainActor in cancel() }
        }
    }
}

// MARK: - Floating CoreGraphics Magnifying Pixel Loupe

@MainActor
private final class ColorLoupePanel: NSPanel {
    private let loupeView: ColorLoupeNSView
    private let panelSize = NSSize(width: 176, height: 196)

    init(lang: AppLanguage) {
        self.loupeView = ColorLoupeNSView(frame: NSRect(origin: .zero, size: panelSize), lang: lang)
        super.init(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isReleasedWhenClosed = false
        self.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.contentView = loupeView
    }

    func update(screenPoint: NSPoint, gridImage: CGImage?, gridSize: Int, color: PickedColor?) {
        loupeView.gridImage = gridImage
        loupeView.gridSize = gridSize
        loupeView.color = color
        loupeView.needsDisplay = true

        let visible = NSScreen.screens.first(where: { NSMouseInRect(screenPoint, $0.frame, false) })?.frame
            ?? NSScreen.main?.frame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let offset: CGFloat = 22
        var x = screenPoint.x + offset
        var y = screenPoint.y - panelSize.height - 10
        if x + panelSize.width > visible.maxX - 8 {
            x = screenPoint.x - panelSize.width - offset
        }
        if y < visible.minY + 8 {
            y = min(visible.maxY - panelSize.height - 8, screenPoint.y + offset)
        }
        setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }
}

@MainActor
private final class ColorLoupeNSView: NSView {
    var gridImage: CGImage?
    var gridSize: Int = 13
    var color: PickedColor?
    private let lang: AppLanguage

    init(frame: NSRect, lang: AppLanguage) {
        self.lang = lang
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        let loupeDiameter: CGFloat = 128
        let loupeRect = CGRect(
            x: (bounds.width - loupeDiameter) / 2,
            y: bounds.height - loupeDiameter - 6,
            width: loupeDiameter,
            height: loupeDiameter
        )

        // Drop shadow for circular loupe
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 10, color: NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.setFillColor(NSColor(calibratedWhite: 0.12, alpha: 0.96).cgColor)
        ctx.fillEllipse(in: loupeRect)
        ctx.restoreGState()

        // Clipped nearest-neighbor pixel grid
        ctx.saveGState()
        ctx.addEllipse(in: loupeRect)
        ctx.clip()

        if let gridImage {
            ctx.interpolationQuality = .none
            ctx.draw(gridImage, in: loupeRect)
        }

        // Subtle pixel gridlines
        let n = max(3, gridSize)
        let cell = loupeDiameter / CGFloat(n)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
        ctx.setLineWidth(0.5)
        for i in 1..<n {
            let d = CGFloat(i) * cell
            ctx.move(to: CGPoint(x: loupeRect.minX + d, y: loupeRect.minY))
            ctx.addLine(to: CGPoint(x: loupeRect.minX + d, y: loupeRect.maxY))
            ctx.move(to: CGPoint(x: loupeRect.minX, y: loupeRect.minY + d))
            ctx.addLine(to: CGPoint(x: loupeRect.maxX, y: loupeRect.minY + d))
        }
        ctx.strokePath()

        // High-contrast 1-pixel center reticle box
        let centerIdx = n / 2
        let reticleRect = CGRect(
            x: loupeRect.minX + CGFloat(centerIdx) * cell,
            y: loupeRect.minY + CGFloat(centerIdx) * cell,
            width: cell,
            height: cell
        )
        let isBrightCenter = (color?.relativeLuminance ?? 0.5) > 0.62
        ctx.setStrokeColor((isBrightCenter ? NSColor.black : NSColor.white).withAlphaComponent(0.95).cgColor)
        ctx.setLineWidth(1.6)
        ctx.stroke(reticleRect)
        ctx.setStrokeColor((isBrightCenter ? NSColor.white : NSColor.black).withAlphaComponent(0.65).cgColor)
        ctx.setLineWidth(0.75)
        ctx.stroke(reticleRect.insetBy(dx: -1, dy: -1))
        ctx.restoreGState()

        // Outer ring tinted with live picked color
        let ringColor: NSColor = if let color {
            NSColor(srgbRed: CGFloat(color.red) / 255.0, green: CGFloat(color.green) / 255.0, blue: CGFloat(color.blue) / 255.0, alpha: 1.0)
        } else {
            NSColor.controlAccentColor
        }
        ctx.setStrokeColor(ringColor.cgColor)
        ctx.setLineWidth(3.5)
        ctx.strokeEllipse(in: loupeRect.insetBy(dx: 1.5, dy: 1.5))
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.55).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: loupeRect)

        // Live color badge pill below the loupe
        let badgeRect = CGRect(x: 8, y: 6, width: bounds.width - 16, height: 48)
        let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 12, cornerHeight: 12, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 6, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.addPath(badgePath)
        ctx.setFillColor(NSColor(calibratedWhite: 0.10, alpha: 0.90).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.addPath(badgePath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.20).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokePath()

        let swatchRect = CGRect(x: badgeRect.minX + 9, y: badgeRect.minY + 12, width: 24, height: 24)
        let swatchPath = CGPath(roundedRect: swatchRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.addPath(swatchPath)
        ctx.setFillColor(ringColor.cgColor)
        ctx.fillPath()
        ctx.addPath(swatchPath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokePath()

        let hexText = (color?.hexString ?? "#------") as NSString
        let rgbText = (color?.rgbString ?? "rgb(-, -, -)") as NSString
        let hexAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .bold),
            .foregroundColor: NSColor.white,
        ]
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9.5, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.72),
        ]
        hexText.draw(at: NSPoint(x: swatchRect.maxX + 9, y: badgeRect.maxY - 22), withAttributes: hexAttrs)
        rgbText.draw(at: NSPoint(x: swatchRect.maxX + 9, y: badgeRect.minY + 8), withAttributes: subAttrs)
        _ = lang
    }
}
