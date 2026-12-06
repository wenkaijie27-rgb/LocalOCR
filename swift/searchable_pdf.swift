import AppKit
import CoreGraphics
import CoreText
import Darwin
import Foundation
import ImageIO
import PDFKit

struct LineJSON: Decodable {
    let text: String?
    let bbox: [Double]? // [y0, x0, y1, x1] normalized 0...1000 top-left origin
}

struct RegionJSON: Decodable {
    let label: String?
    let bbox: [Double]?
    let text: String?
}

struct PageJSON: Decodable {
    let page: Int
    let width: Double?
    let height: Double?
    let lines: [LineJSON]?
    let regions: [RegionJSON]?
}

struct DocumentJSON: Decodable {
    let pages: [PageJSON]
}

func cleanTextForPDF(_ raw: String) -> String {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty || text == "<!-- image -->" { return "" }
    let lines = text.components(separatedBy: .newlines).compactMap { line -> String? in
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        if trimmed.hasPrefix("|") && trimmed.hasSuffix("|") {
            let stripped = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "| "))
            let onlyDashes = stripped.replacingOccurrences(of: "|", with: "")
                .replacingOccurrences(of: ":", with: "")
                .replacingOccurrences(of: "-", with: "")
                .trimmingCharacters(in: .whitespaces)
            if onlyDashes.isEmpty { return nil }
            return trimmed
                .trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                .split(separator: "|")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .joined(separator: "  ")
        }
        return trimmed
    }
    text = lines.joined(separator: "\n")
    if text.contains("<table") || text.contains("<td") || text.contains("<tr") {
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return text
}

func pdfBox(from normalizedBBox: [Double]?, pageRect: CGRect) -> CGRect {
    let bbox = normalizedBBox ?? [0, 0, 1000, 1000]
    let y0 = bbox.count > 0 ? max(0.0, min(1000.0, bbox[0])) : 0.0
    let x0 = bbox.count > 1 ? max(0.0, min(1000.0, bbox[1])) : 0.0
    let y1 = bbox.count > 2 ? max(0.0, min(1000.0, bbox[2])) : 1000.0
    let x1 = bbox.count > 3 ? max(0.0, min(1000.0, bbox[3])) : 1000.0

    let left = pageRect.minX + CGFloat(x0 / 1000.0) * pageRect.width
    let right = pageRect.minX + CGFloat(x1 / 1000.0) * pageRect.width
    let topFromBottom = pageRect.maxY - CGFloat(y0 / 1000.0) * pageRect.height
    let bottomFromBottom = pageRect.maxY - CGFloat(y1 / 1000.0) * pageRect.height

    let width = max(12.0, right - left)
    let height = max(8.0, topFromBottom - bottomFromBottom)
    return CGRect(x: left, y: bottomFromBottom, width: width, height: height)
}

func makeAttributedString(_ text: String, fontSize: CGFloat) -> CFAttributedString? {
    let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
    let attrs: [CFString: Any] = [
        kCTFontAttributeName: font,
        kCTLigatureAttributeName: 0 as CFNumber,
    ]
    return CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary)
}

func drawLineLevelOverlay(_ lines: [LineJSON], pageRect: CGRect, in ctx: CGContext) {
    ctx.saveGState()
    ctx.setTextDrawingMode(.invisible)
    ctx.textMatrix = .identity

    for item in lines {
        let raw = (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { continue }

        let rect = pdfBox(from: item.bbox, pageRect: pageRect)
        var fontSize = max(5.0, min(42.0, rect.height * 0.86))

        guard var attr = makeAttributedString(raw, fontSize: fontSize) else { continue }
        var ctLine = CTLineCreateWithAttributedString(attr)
        let typoWidth = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
        if typoWidth > rect.width && typoWidth > 1 {
            fontSize = max(4.0, fontSize * (rect.width / typoWidth) * 0.98)
            if let resized = makeAttributedString(raw, fontSize: fontSize) {
                attr = resized
                ctLine = CTLineCreateWithAttributedString(attr)
            }
        }

        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: rect.minX, y: max(pageRect.minY + 1, rect.minY + rect.height * 0.16))
        CTLineDraw(ctLine, ctx)
    }

    ctx.restoreGState()
}

func drawRegionWrappedOverlay(_ regions: [RegionJSON], pageRect: CGRect, in ctx: CGContext) {
    ctx.saveGState()
    ctx.setTextDrawingMode(.invisible)
    ctx.textMatrix = .identity

    for region in regions {
        let cleaned = cleanTextForPDF(region.text ?? "")
        if cleaned.isEmpty { continue }

        let rect = pdfBox(from: region.bbox, pageRect: pageRect)
        let maxSize: CGFloat = min(28.0, max(10.0, rect.height * 0.5))
        let minSize: CGFloat = 4.0

        // Binary search the largest font size whose CTFramesetter wrapped layout fits inside rect
        var low = minSize
        var high = maxSize
        var bestSize = minSize
        for _ in 0..<12 {
            let mid = (low + high) * 0.5
            guard let attr = makeAttributedString(cleaned, fontSize: mid) else { break }
            let framesetter = CTFramesetterCreateWithAttributedString(attr)
            let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter,
                CFRangeMake(0, 0),
                nil,
                CGSize(width: rect.width, height: CGFloat.greatestFiniteMagnitude),
                nil
            )
            if suggested.height <= rect.height * 1.04 {
                bestSize = mid
                low = mid
            } else {
                high = mid
            }
        }

        guard let finalAttr = makeAttributedString(cleaned, fontSize: bestSize) else { continue }
        let framesetter = CTFramesetterCreateWithAttributedString(finalAttr)
        // Slightly expand height only if even 4pt overflows, ensuring zero text loss
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRangeMake(0, 0),
            nil,
            CGSize(width: rect.width, height: CGFloat.greatestFiniteMagnitude),
            nil
        )
        let drawHeight = max(rect.height, suggested.height + 4.0)
        let drawY = max(pageRect.minY, rect.maxY - drawHeight)
        let frameRect = CGRect(x: rect.minX, y: drawY, width: rect.width, height: drawHeight)
        let path = CGPath(rect: frameRect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), path, nil)
        CTFrameDraw(frame, ctx)
    }

    ctx.restoreGState()
}

func drawPageTextLayer(pageData: PageJSON, pageRect: CGRect, in ctx: CGContext) {
    if let lines = pageData.lines, !lines.isEmpty {
        drawLineLevelOverlay(lines, pageRect: pageRect, in: ctx)
    } else if let regions = pageData.regions, !regions.isEmpty {
        drawRegionWrappedOverlay(regions, pageRect: pageRect, in: ctx)
    }
}

func buildSearchablePDF(sourceURL: URL, jsonURL: URL, outputURL: URL) throws {
    let jsonData = try Data(contentsOf: jsonURL)
    let docJSON = try JSONDecoder().decode(DocumentJSON.self, from: jsonData)
    let ext = sourceURL.pathExtension.lowercased()

    let fm = FileManager.default
    try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

    let tmpOut = outputURL.deletingLastPathComponent()
        .appendingPathComponent(".localocr_\(UUID().uuidString).tmp")
    defer { try? fm.removeItem(at: tmpOut) }

    if ext == "pdf" {
        guard let pdfDoc = PDFDocument(url: sourceURL), pdfDoc.pageCount > 0 else {
            throw NSError(domain: "searchable-pdf", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法打开源 PDF: \(sourceURL.path)"])
        }
        var mediaBox = pdfDoc.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(tmpOut as CFURL, mediaBox: &mediaBox, nil) else {
            let errStr = String(cString: strerror(errno))
            let nameBytes = outputURL.lastPathComponent.utf8.count
            throw NSError(domain: "searchable-pdf", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法创建输出 PDF 上下文 (errno=\(errno): \(errStr), outBytes=\(nameBytes))"])
        }

        for pageIdx in 0..<pdfDoc.pageCount {
            autoreleasepool {
                guard let page = pdfDoc.page(at: pageIdx) else { return }
                var box = page.bounds(for: .mediaBox)
                let pageInfo: [CFString: Any] = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)]
                ctx.beginPDFPage(pageInfo as CFDictionary)
                ctx.saveGState()
                page.draw(with: .mediaBox, to: ctx)
                ctx.restoreGState()

                if pageIdx < docJSON.pages.count {
                    drawPageTextLayer(pageData: docJSON.pages[pageIdx], pageRect: box, in: ctx)
                }
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
    } else {
        guard let imgSrc = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(imgSrc, 0, nil) else {
            throw NSError(domain: "searchable-pdf", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法读取源图片: \(sourceURL.path)"])
        }

        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        let scale: CGFloat = w > 1200 ? 0.5 : 1.0
        var box = CGRect(x: 0, y: 0, width: max(1, w * scale), height: max(1, h * scale))
        guard let ctx = CGContext(tmpOut as CFURL, mediaBox: &box, nil) else {
            let errStr = String(cString: strerror(errno))
            let nameBytes = outputURL.lastPathComponent.utf8.count
            throw NSError(domain: "searchable-pdf", code: 4, userInfo: [NSLocalizedDescriptionKey: "无法创建图片 PDF 上下文 (errno=\(errno): \(errStr), outBytes=\(nameBytes))"])
        }

        let pageInfo: [CFString: Any] = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)]
        ctx.beginPDFPage(pageInfo as CFDictionary)
        ctx.draw(cgImage, in: box)
        if let firstPage = docJSON.pages.first {
            drawPageTextLayer(pageData: firstPage, pageRect: box, in: ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()
    }

    if fm.fileExists(atPath: outputURL.path) {
        try fm.removeItem(at: outputURL)
    }
    try fm.moveItem(at: tmpOut, to: outputURL)
}

let args = CommandLine.arguments
guard args.count == 4 else {
    fputs("Usage: searchable-pdf <source_pdf_or_image> <ocr_json_path> <output_pdf_path>\n", stderr)
    exit(1)
}

do {
    try buildSearchablePDF(
        sourceURL: URL(fileURLWithPath: args[1]),
        jsonURL: URL(fileURLWithPath: args[2]),
        outputURL: URL(fileURLWithPath: args[3])
    )
} catch {
    fputs("Error: \(error.localizedDescription)\n", stderr)
    exit(2)
}
