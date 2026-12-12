import Accelerate
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ScrollExportFormat: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case png
    case jpeg
    case heic
    case pdf
    case markdown

    public var id: String { rawValue }

    public var isLiteSupported: Bool {
        self != .markdown
    }

    public static var liteCases: [ScrollExportFormat] {
        allCases.filter(\.isLiteSupported)
    }

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        case .pdf: "pdf"
        case .markdown: "md"
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .png: L10n.t("PNG 无损长图", "PNG Lossless", lang)
        case .jpeg: L10n.t("JPEG 高效压缩", "JPEG Compact", lang)
        case .heic: L10n.t("HEIC 苹果高效图", "HEIC High Efficiency", lang)
        case .pdf: L10n.t("PDF 长页文档", "PDF Document", lang)
        case .markdown: L10n.t("Markdown (.md) 识别全文", "Markdown (.md) OCR Text", lang)
        }
    }

    public var shortLabel: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        case .pdf: "PDF"
        case .markdown: "MD"
        }
    }
}

public struct ScrollCropInsets: Equatable, Hashable, Sendable {
    public var top: Double
    public var bottom: Double
    public var left: Double
    public var right: Double

    public static let zero = ScrollCropInsets(top: 0, bottom: 0, left: 0, right: 0)

    public init(top: Double = 0, bottom: Double = 0, left: Double = 0, right: Double = 0) {
        self.top = min(0.45, max(0.0, top))
        self.bottom = min(0.45, max(0.0, bottom))
        self.left = min(0.45, max(0.0, left))
        self.right = min(0.45, max(0.0, right))
    }

    public var isZero: Bool {
        top < 0.001 && bottom < 0.001 && left < 0.001 && right < 0.001
    }

    public func croppedPixelRect(width: Int, height: Int) -> CGRect {
        let w = max(1, width)
        let h = max(1, height)
        let x0 = Int((Double(w) * left).rounded())
        let x1 = Int((Double(w) * (1.0 - right)).rounded())
        let y0 = Int((Double(h) * top).rounded())
        let y1 = Int((Double(h) * (1.0 - bottom)).rounded())
        let finalX0 = max(0, min(w - 2, x0))
        let finalX1 = max(finalX0 + 2, min(w, x1))
        let finalY0 = max(0, min(h - 2, y0))
        let finalY1 = max(finalY0 + 2, min(h, y1))
        return CGRect(x: finalX0, y: finalY0, width: finalX1 - finalX0, height: finalY1 - finalY0)
    }
}

public struct ScrollOCRChunk: Equatable, Hashable, Sendable {
    public let startY: Int
    public let endY: Int
    public let text: String

    public init(startY: Int, endY: Int, text: String) {
        self.startY = startY
        self.endY = endY
        self.text = text
    }
}

public enum ScrollStitchUpdate: Equatable, Sendable {
    case initialized(width: Int, height: Int)
    case unchanged
    case appended(deltaY: Int, totalHeight: Int, stickyTop: Int, stickyBottom: Int)
    case lostTracking
    case limitReached(totalHeight: Int)
}

public struct ScrollStitchConfiguration: Sendable {
    public let maxSampleWidth: Int
    public let maxCanvasHeightPixels: Int
    public let maxMatchErrorThreshold: Float
    public let staticRowLumaThreshold: Float
    public let minShiftPixels: Int

    public init(
        maxSampleWidth: Int = 220,
        maxCanvasHeightPixels: Int = 36_000,
        maxMatchErrorThreshold: Float = 14.0,
        staticRowLumaThreshold: Float = 2.0,
        minShiftPixels: Int = 6
    ) {
        self.maxSampleWidth = maxSampleWidth
        self.maxCanvasHeightPixels = maxCanvasHeightPixels
        self.maxMatchErrorThreshold = maxMatchErrorThreshold
        self.staticRowLumaThreshold = staticRowLumaThreshold
        self.minShiftPixels = minShiftPixels
    }
}

private struct GrayscaleSample {
    let width: Int
    let height: Int
    let luma: [Float] // row-major 0...255
}

private struct AppendedStrip {
    let image: CGImage
    let dynamicOffsetY: Int
    let height: Int
}

public final class ScrollStitchEngine: @unchecked Sendable {
    private let lock = NSLock()
    private let config: ScrollStitchConfiguration

    private var frameWidth: Int = 0
    private var frameHeight: Int = 0
    private var firstFrame: CGImage?
    private var latestFrame: CGImage?
    private var previousSample: GrayscaleSample?

    private var stickyTopPixels: Int = 0
    private var stickyBottomPixels: Int = 0
    private var hasLockedStickyRegions: Bool = false

    private var initialDynamicBodyHeight: Int = 0
    private var strips: [AppendedStrip] = []
    private var dynamicAccumulatedHeight: Int = 0

    public init(configuration: ScrollStitchConfiguration = ScrollStitchConfiguration()) {
        self.config = configuration
    }

    public var currentTotalHeight: Int {
        lock.lock()
        defer { lock.unlock() }
        guard firstFrame != nil else { return 0 }
        return stickyTopPixels + dynamicAccumulatedHeight + stickyBottomPixels
    }

    public var currentWidth: Int {
        lock.lock()
        defer { lock.unlock() }
        return frameWidth
    }

    public var stickyInsets: (top: Int, bottom: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (stickyTopPixels, stickyBottomPixels)
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        frameWidth = 0
        frameHeight = 0
        firstFrame = nil
        latestFrame = nil
        previousSample = nil
        stickyTopPixels = 0
        stickyBottomPixels = 0
        hasLockedStickyRegions = false
        initialDynamicBodyHeight = 0
        strips.removeAll()
        dynamicAccumulatedHeight = 0
    }

    @discardableResult
    public func ingest(frame: CGImage) -> ScrollStitchUpdate {
        guard let sample = Self.downsampleGrayscale(frame, maxWidth: config.maxSampleWidth) else {
            return .lostTracking
        }

        lock.lock()
        defer { lock.unlock() }

        guard let prev = previousSample,
              frame.width == frameWidth,
              frame.height == frameHeight,
              sample.width == prev.width,
              sample.height == prev.height else {
            // Initialize canvas with first frame
            frameWidth = frame.width
            frameHeight = frame.height
            firstFrame = frame
            latestFrame = frame
            previousSample = sample
            stickyTopPixels = 0
            stickyBottomPixels = 0
            hasLockedStickyRegions = false
            initialDynamicBodyHeight = frame.height
            strips.removeAll()
            dynamicAccumulatedHeight = frame.height
            return .initialized(width: frameWidth, height: frameHeight)
        }

        let currentTotal = stickyTopPixels + dynamicAccumulatedHeight + stickyBottomPixels
        if currentTotal >= config.maxCanvasHeightPixels {
            return .limitReached(totalHeight: currentTotal)
        }

        let rowDiffs = Self.computeRowAbsDiffs(prev: prev, cur: sample)
        let wholeMeanDiff = rowDiffs.reduce(0, +) / Float(max(1, rowDiffs.count))
        if wholeMeanDiff < 1.2 {
            return .unchanged
        }

        // Detect persistent sticky header & footer bars across scrolling frames
        let scaleY = Double(frameHeight) / Double(max(1, sample.height))
        if !hasLockedStickyRegions {
            let maxTopRows = Int(Double(sample.height) * 0.24)
            let maxBottomRows = Int(Double(sample.height) * 0.22)

            var topRows = 0
            while topRows < maxTopRows && rowDiffs[topRows] < config.staticRowLumaThreshold {
                topRows += 1
            }
            var botRows = 0
            while botRows < maxBottomRows && rowDiffs[sample.height - 1 - botRows] < config.staticRowLumaThreshold {
                botRows += 1
            }

            // Require significant interior motion so we don't freeze a partially idle screen as sticky chrome
            let interiorStart = min(sample.height - 1, topRows)
            let interiorEnd = max(interiorStart + 1, sample.height - botRows)
            let interiorAvg = rowDiffs[interiorStart..<interiorEnd].reduce(0, +) / Float(interiorEnd - interiorStart)

            if interiorAvg > 3.5 {
                let candidateTop = Int((Double(topRows) * scaleY).rounded(.down))
                let candidateBot = Int((Double(botRows) * scaleY).rounded(.down))
                // Ignore trivial 1-5px border artifacts unless genuine bar (>= 14px)
                let finalTop = candidateTop >= 14 ? candidateTop : 0
                let finalBot = candidateBot >= 14 ? candidateBot : 0
                if finalTop + finalBot < frameHeight - 80 {
                    stickyTopPixels = finalTop
                    stickyBottomPixels = finalBot
                    initialDynamicBodyHeight = max(1, frameHeight - stickyTopPixels - stickyBottomPixels)
                    if strips.isEmpty {
                        dynamicAccumulatedHeight = initialDynamicBodyHeight
                    }
                    hasLockedStickyRegions = true
                }
            }
        }

        let dynStartSample = min(sample.height - 10, max(0, Int((Double(stickyTopPixels) / max(1.0, scaleY)).rounded())))
        let dynEndSample = max(dynStartSample + 10, sample.height - Int((Double(stickyBottomPixels) / max(1.0, scaleY)).rounded()))
        let dynRows = dynEndSample - dynStartSample
        guard dynRows >= 24 else {
            return .lostTracking
        }

        guard let shiftSampleRows = Self.findDownwardScrollOffset(
            prev: prev,
            cur: sample,
            dynStartRow: dynStartSample,
            dynEndRow: dynEndSample,
            maxError: config.maxMatchErrorThreshold
        ) else {
            return .lostTracking
        }

        let shiftFullPixels = Int((Double(shiftSampleRows) * scaleY).rounded())
        if shiftFullPixels < config.minShiftPixels {
            return .unchanged
        }

        let dynBottomPixel = frameHeight - stickyBottomPixels
        let clampedShift = min(frameHeight - stickyTopPixels - stickyBottomPixels, shiftFullPixels)
        let stripY = max(stickyTopPixels, dynBottomPixel - clampedShift)
        let stripHeight = dynBottomPixel - stripY
        guard stripHeight >= config.minShiftPixels,
              let stripImage = frame.cropping(to: CGRect(x: 0, y: stripY, width: frameWidth, height: stripHeight)) else {
            return .lostTracking
        }

        let stripOffsetY = dynamicAccumulatedHeight
        strips.append(AppendedStrip(image: stripImage, dynamicOffsetY: stripOffsetY, height: stripHeight))
        dynamicAccumulatedHeight += stripHeight
        latestFrame = frame
        previousSample = sample

        let newTotal = stickyTopPixels + dynamicAccumulatedHeight + stickyBottomPixels
        return .appended(deltaY: stripHeight, totalHeight: newTotal, stickyTop: stickyTopPixels, stickyBottom: stickyBottomPixels)
    }

    public func buildStitchedImage() -> CGImage? {
        lock.lock()
        guard let firstFrame else {
            lock.unlock()
            return nil
        }
        let w = frameWidth
        let fH = frameHeight
        let topPx = stickyTopPixels
        let botPx = stickyBottomPixels
        let totalH = topPx + dynamicAccumulatedHeight + botPx
        let bodyHeight = max(1, min(fH - topPx - botPx, initialDynamicBodyHeight))
        let stripsSnapshot = strips
        let latest = latestFrame ?? firstFrame
        lock.unlock()

        guard w > 0, totalH > 0 else { return nil }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: w,
                  height: totalH,
                  bitsPerComponent: 8,
                  bytesPerRow: w * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        // CoreGraphics origin (0,0) is bottom-left; image y=0 at top maps to cgY = totalH - srcH - dstTopY.
        func drawSlice(_ cg: CGImage, srcY: Int, srcH: Int, dstTopY: Int) {
            guard srcH > 0 else { return }
            let cropRect = CGRect(x: 0, y: srcY, width: w, height: srcH)
            guard let sub = cg.cropping(to: cropRect) else { return }
            let cgY = totalH - dstTopY - srcH
            ctx.draw(sub, in: CGRect(x: 0, y: cgY, width: w, height: srcH))
        }

        if topPx > 0 {
            drawSlice(firstFrame, srcY: 0, srcH: topPx, dstTopY: 0)
        }
        drawSlice(firstFrame, srcY: topPx, srcH: bodyHeight, dstTopY: topPx)

        for strip in stripsSnapshot {
            let dstTopY = topPx + strip.dynamicOffsetY
            let cgY = totalH - dstTopY - strip.height
            ctx.draw(strip.image, in: CGRect(x: 0, y: cgY, width: w, height: strip.height))
        }

        if botPx > 0 {
            drawSlice(latest, srcY: max(0, fH - botPx), srcH: botPx, dstTopY: topPx + dynamicAccumulatedHeight)
        }

        return ctx.makeImage()
    }

    /// Extracts a horizontal slice from the current stitched canvas in `[fromY, toY)` top-down pixel coordinates.
    public func extractSlice(fromY: Int, toY: Int) -> CGImage? {
        guard let full = buildStitchedImage() else { return nil }
        let y0 = max(0, min(full.height - 2, fromY))
        let y1 = max(y0 + 2, min(full.height, toY))
        return full.cropping(to: CGRect(x: 0, y: y0, width: full.width, height: y1 - y0))
    }

    // MARK: - Grayscale & Matching Kernels

    private static func downsampleGrayscale(_ image: CGImage, maxWidth: Int) -> GrayscaleSample? {
        let srcW = image.width
        let srcH = image.height
        guard srcW > 8, srcH > 8 else { return nil }

        let targetW = min(maxWidth, srcW)
        let scale = Double(targetW) / Double(srcW)
        let targetH = max(8, Int((Double(srcH) * scale).rounded()))

        guard let graySpace = CGColorSpace(name: CGColorSpace.linearGray),
              let ctx = CGContext(
                  data: nil,
                  width: targetW,
                  height: targetH,
                  bitsPerComponent: 8,
                  bytesPerRow: targetW,
                  space: graySpace,
                  bitmapInfo: CGImageAlphaInfo.none.rawValue
              ) else {
            return nil
        }

        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        guard let raw = ctx.data else { return nil }

        let count = targetW * targetH
        let bytes = UnsafeBufferPointer(start: raw.assumingMemoryBound(to: UInt8.self), count: count)
        var floats = [Float](repeating: 0, count: count)
        vDSP_vfltu8(bytes.baseAddress!, 1, &floats, 1, vDSP_Length(count))
        return GrayscaleSample(width: targetW, height: targetH, luma: floats)
    }

    private static func computeRowAbsDiffs(prev: GrayscaleSample, cur: GrayscaleSample) -> [Float] {
        let w = prev.width
        let h = prev.height
        var diffs = [Float](repeating: 0, count: w * h)
        vDSP_vsub(cur.luma, 1, prev.luma, 1, &diffs, 1, vDSP_Length(w * h))
        vDSP_vabs(diffs, 1, &diffs, 1, vDSP_Length(w * h))

        var rowMeans = [Float](repeating: 0, count: h)
        let invW = 1.0 / Float(max(1, w))
        diffs.withUnsafeBufferPointer { buf in
            for r in 0..<h {
                var sum: Float = 0
                vDSP_sve(buf.baseAddress! + (r * w), 1, &sum, vDSP_Length(w))
                rowMeans[r] = sum * invW
            }
        }
        return rowMeans
    }

    /// Searches where the bottom band of `prev`'s dynamic area appears higher inside `cur`'s dynamic area.
    /// Returns the positive downward scroll distance (in sample rows), or `nil` if no confident match exists.
    private static func findDownwardScrollOffset(
        prev: GrayscaleSample,
        cur: GrayscaleSample,
        dynStartRow: Int,
        dynEndRow: Int,
        maxError: Float
    ) -> Int? {
        let w = prev.width
        let dynH = dynEndRow - dynStartRow
        let bandRows = max(12, min(64, dynH / 3))
        let maxShift = dynH - bandRows - 2
        guard maxShift >= 2 else { return nil }

        let templateStartRow = dynEndRow - bandRows
        let bandLen = bandRows * w
        let invLen = 1.0 / Float(bandLen)
        var scratch = [Float](repeating: 0, count: bandLen)

        func meanError(curStartRow: Int) -> Float {
            let prevOffset = templateStartRow * w
            let curOffset = curStartRow * w
            prev.luma.withUnsafeBufferPointer { pBuf in
                cur.luma.withUnsafeBufferPointer { cBuf in
                    vDSP_vsub(cBuf.baseAddress! + curOffset, 1, pBuf.baseAddress! + prevOffset, 1, &scratch, 1, vDSP_Length(bandLen))
                }
            }
            vDSP_vabs(scratch, 1, &scratch, 1, vDSP_Length(bandLen))
            var sum: Float = 0
            vDSP_sve(scratch, 1, &sum, vDSP_Length(bandLen))
            return sum * invLen
        }

        // Quick check at 0 shift
        let zeroErr = meanError(curStartRow: templateStartRow)

        var bestShift = 0
        var bestErr: Float = .greatestFiniteMagnitude

        // Coarse pass every 3 rows
        var shift = 2
        while shift <= maxShift {
            let candRow = templateStartRow - shift
            let err = meanError(curStartRow: candRow)
            if err < bestErr {
                bestErr = err
                bestShift = shift
            }
            shift += 3
        }

        // Fine pass around bestShift ± 3
        let fineLo = max(1, bestShift - 3)
        let fineHi = min(maxShift, bestShift + 3)
        for candShift in fineLo...fineHi {
            let err = meanError(curStartRow: templateStartRow - candShift)
            if err < bestErr {
                bestErr = err
                bestShift = candShift
            }
        }

        // If 0-shift was actually significantly better (e.g. uniform background or tiny blink), treat as no scroll
        if zeroErr <= bestErr && zeroErr < 2.0 {
            return 0
        }

        guard bestErr <= maxError, bestShift >= 1 else {
            return nil
        }

        // Reject featureless flat surfaces unless diff improves meaningfully over zero-shift error
        if bestErr > zeroErr * 0.95 && zeroErr < maxError && bestShift > bandRows {
            return nil
        }

        return bestShift
    }
}

public enum ScrollCaptureRenderer {
    public static func crop(_ image: CGImage, insets: ScrollCropInsets) -> CGImage? {
        if insets.isZero { return image }
        let rect = insets.croppedPixelRect(width: image.width, height: image.height)
        return image.cropping(to: rect)
    }

    public static func applyNativeMacShadow(
        to image: CGImage,
        cornerRadius: CGFloat = 12,
        padding: CGFloat = 34
    ) -> CGImage? {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        guard w > 4, h > 4 else { return image }

        let canvasW = Int((w + padding * 2).rounded())
        let canvasH = Int((h + padding * 2).rounded())
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: canvasW * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return image
        }

        ctx.clear(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        let contentRect = CGRect(x: padding, y: padding, width: w, height: h)
        let effectiveRadius = min(cornerRadius, min(w, h) * 0.15)
        let clipPath = CGPath(roundedRect: contentRect, cornerWidth: effectiveRadius, cornerHeight: effectiveRadius, transform: nil)

        // Authentic macOS window capture drop shadow (key + soft ambient)
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -10),
            blur: 24,
            color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.44)
        )
        ctx.addPath(clipPath)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()

        // Draw crisp rounded content image
        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()
        ctx.draw(image, in: contentRect)
        ctx.restoreGState()

        // Subtle 1px hairline border matching macOS glass windows
        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.16))
        ctx.setLineWidth(1.0)
        ctx.strokePath()
        ctx.restoreGState()

        return ctx.makeImage()
    }

    public static func renderFinalImage(
        from stitched: CGImage,
        cropInsets: ScrollCropInsets,
        includeShadow: Bool
    ) -> CGImage? {
        guard let cropped = crop(stitched, insets: cropInsets) else { return nil }
        return includeShadow ? applyNativeMacShadow(to: cropped) : cropped
    }

    public static func mergeOCRChunks(_ chunks: [ScrollOCRChunk], keptPixelRange: ClosedRange<Int>) -> String {
        let sorted = chunks
            .filter { $0.endY >= keptPixelRange.lowerBound && $0.startY <= keptPixelRange.upperBound }
            .sorted { $0.startY < $1.startY }

        var mergedLines: [String] = []
        var recentTailWindow: [String] = []

        for chunk in sorted {
            let lines = chunk.text
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }

            // Deduplicate overlap at chunk boundary (check suffix of previous vs prefix of current)
            var skipCount = 0
            if !recentTailWindow.isEmpty {
                let maxCheck = min(recentTailWindow.count, lines.count, 5)
                for overlapLen in stride(from: maxCheck, through: 1, by: -1) {
                    let prevSuffix = Array(recentTailWindow.suffix(overlapLen))
                    let curPrefix = Array(lines.prefix(overlapLen))
                    if prevSuffix == curPrefix {
                        skipCount = overlapLen
                        break
                    }
                }
            }

            let additions = lines.dropFirst(skipCount)
            mergedLines.append(contentsOf: additions)
            recentTailWindow = Array(mergedLines.suffix(8))
        }

        return mergedLines.joined(separator: "\n")
    }

    public static func copyToPasteboard(_ image: CGImage) {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let pngData = rep.representation(using: .png, properties: [:]) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(pngData, forType: .png)
    }

    @discardableResult
    public static func export(
        stitchedImage: CGImage,
        includeShadow: Bool,
        cropInsets: ScrollCropInsets,
        formats: Set<ScrollExportFormat>,
        outputDirectory: URL,
        baseName: String? = nil,
        markdownText: String? = nil
    ) throws -> [URL] {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        guard let finalImage = renderFinalImage(from: stitchedImage, cropInsets: cropInsets, includeShadow: includeShadow) else {
            throw NSError(domain: "LocalOCR.ScrollCapture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to render final stitched image"])
        }

        let stamp: String = {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyyMMdd_HHmmss"
            return fmt.string(from: Date())
        }()
        let stem = (baseName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? baseName!
            : "LocalOCR_Scroll_\(stamp)"

        var written: [URL] = []

        for format in ScrollExportFormat.allCases where formats.contains(format) {
            let outURL = uniqueURL(in: outputDirectory, stem: stem, ext: format.fileExtension)
            switch format {
            case .png:
                try writeImage(finalImage, type: UTType.png.identifier, properties: [:], to: outURL)
                written.append(outURL)
            case .jpeg:
                let flattened = flattenToWhiteIfNeeded(finalImage)
                try writeImage(flattened, type: UTType.jpeg.identifier, properties: [kCGImageDestinationLossyCompressionQuality: 0.90], to: outURL)
                written.append(outURL)
            case .heic:
                let targetType = UTType.heic.identifier
                if (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(targetType) == true {
                    try writeImage(finalImage, type: targetType, properties: [kCGImageDestinationLossyCompressionQuality: 0.88], to: outURL)
                    written.append(outURL)
                }
            case .pdf:
                try writeSinglePagePDF(image: finalImage, to: outURL)
                written.append(outURL)
            case .markdown:
                if let markdownText, !markdownText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try markdownText.write(to: outURL, atomically: true, encoding: .utf8)
                    written.append(outURL)
                }
            }
        }

        return written
    }

    private static func uniqueURL(in dir: URL, stem: String, ext: String) -> URL {
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent("\(stem).\(ext)")
        var suffix = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(stem)_\(suffix).\(ext)")
            suffix += 1
        }
        return candidate
    }

    private static func writeImage(
        _ image: CGImage,
        type: String,
        properties: [CFString: Any],
        to url: URL
    ) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else {
            throw NSError(domain: "LocalOCR.ScrollCapture", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot create destination for \(url.lastPathComponent)"])
        }
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "LocalOCR.ScrollCapture", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize \(url.lastPathComponent)"])
        }
    }

    private static func flattenToWhiteIfNeeded(_ image: CGImage) -> CGImage {
        let w = image.width
        let h = image.height
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: w,
                  height: h,
                  bitsPerComponent: 8,
                  bytesPerRow: w * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return image
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    private static func writeSinglePagePDF(image: CGImage, to url: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height))
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw NSError(domain: "LocalOCR.ScrollCapture", code: 4, userInfo: [NSLocalizedDescriptionKey: "Cannot create PDF context"])
        }
        ctx.beginPage(mediaBox: &mediaBox)
        ctx.draw(image, in: mediaBox)
        ctx.endPage()
        ctx.closePDF()
    }
}
