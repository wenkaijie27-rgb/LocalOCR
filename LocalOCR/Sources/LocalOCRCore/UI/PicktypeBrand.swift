import AppKit
import Foundation
import SwiftUI

public enum PicktypeBrand {
    public static let appName = "Picktype"
    public static let liteAppName = "Picktype Lite"

    public static var gitCommit: String {
        let raw = (Bundle.main.infoDictionary?["PicktypeGitCommit"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "main" : raw
    }

    public static var gitRepoURL: String {
        let raw = (Bundle.main.infoDictionary?["PicktypeGitRepoURL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "https://github.com/wenkaijie27-rgb/LocalOCR" : raw
    }

    public static func loadBrandIcon(dark: Bool) -> NSImage? {
        let name = dark ? "Picktype-Dark" : "Picktype-Light"
        if let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "brand"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return loadDockIcon(dark: dark)
    }

    public static func loadDockIcon(dark: Bool) -> NSImage? {
        let name = dark ? "AppIconDark" : "AppIcon"
        if let url = Bundle.main.url(forResource: name, withExtension: "icns"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }
}

public struct PicktypeAppIconView: View {
    @Environment(\.colorScheme) private var colorScheme
    public let size: CGFloat
    public let cornerRadius: CGFloat

    public init(size: CGFloat = 30, cornerRadius: CGFloat? = nil) {
        self.size = size
        self.cornerRadius = cornerRadius ?? max(4, (size * 0.225).rounded())
    }

    public var body: some View {
        let isDark = colorScheme == .dark
        Group {
            if let nsImage = PicktypeBrand.loadBrandIcon(dark: isDark) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .scaledToFit()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(isDark ? Color(white: 0.1) : Color(red: 0.97, green: 0.95, blue: 0.91))
                    Text("a")
                        .font(.system(size: size * 0.62, weight: .bold, design: .serif)) // ui-lint: allow proportional app icon fallback glyph
                        .foregroundStyle(isDark ? Color(red: 0.85, green: 0.9, blue: 0.96) : Color(red: 0.12, green: 0.11, blue: 0.1))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

public enum PicktypeMenuBarIcon {
    /// Monochrome template icon echoing the Picktype "arc-scan a" mark.
    public static func renderTemplateImage(size: CGFloat = 16) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let s = min(rect.width, rect.height)
            let ox = (rect.width - s) * 0.5
            let oy = (rect.height - s) * 0.5

            NSColor.black.setFill()
            NSColor.black.setStroke()

            // Crisp bold serif lowercase "a"
            let font = NSFont(name: "Georgia-Bold", size: s * 0.96)
                ?? NSFont(name: "TimesNewRomanPS-BoldMT", size: s * 0.96)
                ?? NSFont.systemFont(ofSize: s * 0.90, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.black,
            ]
            let glyph = NSAttributedString(string: "a", attributes: attrs)
            let gSize = glyph.size()
            let gx = ox + (s - gSize.width) * 0.56
            let gy = oy + (s - gSize.height) * 0.50 - s * 0.03

            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            // Draw the "a" silhouette clipped gently away from the ascending 16° scan arc gap
            ctx.saveGState()
            let arcGap = NSBezierPath()
            arcGap.move(to: NSPoint(x: ox - 1, y: oy + s * 0.25))
            arcGap.curve(
                to: NSPoint(x: ox + s + 1, y: oy + s * 0.63),
                controlPoint1: NSPoint(x: ox + s * 0.34, y: oy + s * 0.29),
                controlPoint2: NSPoint(x: ox + s * 0.72, y: oy + s * 0.44)
            )
            // Punch out a crisp thin diagonal slit for the scan boundary
            glyph.draw(at: NSPoint(x: gx, y: gy))
            ctx.setBlendMode(.destinationOut)
            arcGap.lineWidth = max(1.0, s * 0.085)
            arcGap.lineCapStyle = .round
            arcGap.stroke()
            ctx.restoreGState()

            // Solid scan boundary arc line
            let arc = NSBezierPath()
            arc.move(to: NSPoint(x: ox + s * 0.04, y: oy + s * 0.27))
            arc.curve(
                to: NSPoint(x: ox + s * 0.97, y: oy + s * 0.62),
                controlPoint1: NSPoint(x: ox + s * 0.35, y: oy + s * 0.31),
                controlPoint2: NSPoint(x: ox + s * 0.71, y: oy + s * 0.45)
            )
            arc.lineWidth = max(0.9, s * 0.075)
            arc.lineCapStyle = .round
            NSColor.black.setStroke()
            arc.stroke()

            // Two subtle scan dots on the left echoing Picktype-Final
            let d1 = s * 0.105
            NSBezierPath(ovalIn: NSRect(x: ox + s * 0.08, y: oy + s * 0.46, width: d1, height: d1)).fill()
            let d2 = s * 0.08
            NSBezierPath(ovalIn: NSRect(x: ox + s * 0.14, y: oy + s * 0.63, width: d2, height: d2)).fill()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = PicktypeBrand.appName
        return img
    }
}
