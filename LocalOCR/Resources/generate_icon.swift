import AppKit
import CoreGraphics
import Foundation

/// Renders a crisp macOS squircle iconset and converts it to AppIcon.icns using iconutil.
func generateAppIcon(outputICNSPath: String) throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("LocalOCRIcon-\(UUID().uuidString)", isDirectory: true)
    let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
    try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let sizes: [(name: String, px: Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]

    for entry in sizes {
        let pngData = try renderIconPNG(pixelSize: entry.px)
        try pngData.write(to: iconsetDir.appendingPathComponent(entry.name))
    }

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNSPath]
    try proc.run()
    proc.waitUntilExit()
    if proc.terminationStatus != 0 {
        throw NSError(domain: "generate_icon", code: Int(proc.terminationStatus), userInfo: [
            NSLocalizedDescriptionKey: "iconutil failed with status \(proc.terminationStatus)",
        ])
    }
}

func renderIconPNG(pixelSize: Int) throws -> Data {
    let size = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "generate_icon", code: 1)
    }
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        throw NSError(domain: "generate_icon", code: 2)
    }

    let bounds = CGRect(x: 0, y: 0, width: size, height: size)
    let inset = size * 0.08
    let cardRect = bounds.insetBy(dx: inset, dy: inset)
    let cornerRadius = cardRect.width * 0.225

    // Soft outer shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.025), blur: size * 0.05, color: NSColor.black.withAlphaComponent(0.32).cgColor)
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)
    NSColor(calibratedRed: 0.09, green: 0.16, blue: 0.34, alpha: 1.0).setFill()
    cardPath.fill()
    ctx.restoreGState()

    // Clip to squircle card and paint deep sapphire/indigo glass gradient
    ctx.saveGState()
    cardPath.addClip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.14, green: 0.42, blue: 0.94, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.16, green: 0.22, blue: 0.56, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.28, alpha: 1.0).cgColor,
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }

    // Subtle radial specular highlight for Liquid Glass feel
    let glowColors = [
        NSColor(calibratedRed: 0.55, green: 0.85, blue: 1.0, alpha: 0.42).cgColor,
        NSColor(calibratedRed: 0.55, green: 0.85, blue: 1.0, alpha: 0.0).cgColor,
    ] as CFArray
    if let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glowGrad,
            startCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.28, y: cardRect.maxY - cardRect.height * 0.22),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.28, y: cardRect.maxY - cardRect.height * 0.22),
            endRadius: cardRect.width * 0.72,
            options: []
        )
    }
    ctx.restoreGState()

    // Specular glass rim stroke
    let rimPath = NSBezierPath(roundedRect: cardRect.insetBy(dx: size * 0.008, dy: size * 0.008), xRadius: cornerRadius, yRadius: cornerRadius)
    rimPath.lineWidth = max(1.0, size * 0.018)
    NSColor.white.withAlphaComponent(0.38).setStroke()
    rimPath.stroke()

    // Crisp viewfinder brackets
    let bracketInset = cardRect.width * 0.22
    let vfRect = cardRect.insetBy(dx: bracketInset, dy: bracketInset)
    let leg = vfRect.width * 0.28
    let strokeW = max(1.5, size * 0.052)

    let vfPath = NSBezierPath()
    vfPath.lineWidth = strokeW
    vfPath.lineCapStyle = .round
    vfPath.lineJoinStyle = .round

    // Top-left
    vfPath.move(to: CGPoint(x: vfRect.minX, y: vfRect.maxY - leg))
    vfPath.line(to: CGPoint(x: vfRect.minX, y: vfRect.maxY))
    vfPath.line(to: CGPoint(x: vfRect.minX + leg, y: vfRect.maxY))
    // Top-right
    vfPath.move(to: CGPoint(x: vfRect.maxX - leg, y: vfRect.maxY))
    vfPath.line(to: CGPoint(x: vfRect.maxX, y: vfRect.maxY))
    vfPath.line(to: CGPoint(x: vfRect.maxX, y: vfRect.maxY - leg))
    // Bottom-right
    vfPath.move(to: CGPoint(x: vfRect.maxX, y: vfRect.minY + leg))
    vfPath.line(to: CGPoint(x: vfRect.maxX, y: vfRect.minY))
    vfPath.line(to: CGPoint(x: vfRect.maxX - leg, y: vfRect.minY))
    // Bottom-left
    vfPath.move(to: CGPoint(x: vfRect.minX + leg, y: vfRect.minY))
    vfPath.line(to: CGPoint(x: vfRect.minX, y: vfRect.minY))
    vfPath.line(to: CGPoint(x: vfRect.minX, y: vfRect.minY + leg))

    NSColor.white.withAlphaComponent(0.95).setStroke()
    vfPath.stroke()

    // Recognized text lines + subtle cyan accent bar inside viewfinder
    let innerWidth = vfRect.width * 0.56
    let startX = vfRect.midX - innerWidth * 0.5
    let lineH = max(1.2, size * 0.038)
    let linePositions: [(yFrac: CGFloat, wFrac: CGFloat, isAccent: Bool)] = [
        (0.62, 1.0, false),
        (0.49, 0.82, false),
        (0.36, 0.58, true),
    ]
    for item in linePositions {
        let barRect = CGRect(
            x: startX,
            y: vfRect.minY + vfRect.height * item.yFrac - lineH * 0.5,
            width: innerWidth * item.wFrac,
            height: lineH
        )
        let barPath = NSBezierPath(roundedRect: barRect, xRadius: lineH * 0.5, yRadius: lineH * 0.5)
        if item.isAccent {
            NSColor(calibratedRed: 0.45, green: 0.92, blue: 1.0, alpha: 0.98).setFill()
        } else {
            NSColor.white.withAlphaComponent(0.88).setFill()
        }
        barPath.fill()
    }

    // Small 4-point sparkle in top-right quadrant of viewfinder
    let spCenter = CGPoint(x: vfRect.maxX - vfRect.width * 0.22, y: vfRect.minY + vfRect.height * 0.36)
    let spR = vfRect.width * 0.13
    let spInner = spR * 0.28
    let spPath = NSBezierPath()
    spPath.move(to: CGPoint(x: spCenter.x, y: spCenter.y + spR))
    spPath.line(to: CGPoint(x: spCenter.x + spInner, y: spCenter.y + spInner))
    spPath.line(to: CGPoint(x: spCenter.x + spR, y: spCenter.y))
    spPath.line(to: CGPoint(x: spCenter.x + spInner, y: spCenter.y - spInner))
    spPath.line(to: CGPoint(x: spCenter.x, y: spCenter.y - spR))
    spPath.line(to: CGPoint(x: spCenter.x - spInner, y: spCenter.y - spInner))
    spPath.line(to: CGPoint(x: spCenter.x - spR, y: spCenter.y))
    spPath.line(to: CGPoint(x: spCenter.x - spInner, y: spCenter.y + spInner))
    spPath.close()
    NSColor(calibratedRed: 0.58, green: 0.96, blue: 1.0, alpha: 1.0).setFill()
    spPath.fill()

    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "generate_icon", code: 3)
    }
    return data
}

let args = CommandLine.arguments
let outPath = args.count > 1 ? args[1] : "AppIcon.icns"
try generateAppIcon(outputICNSPath: outPath)
