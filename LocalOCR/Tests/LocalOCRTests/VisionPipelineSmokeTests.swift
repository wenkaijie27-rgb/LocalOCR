import CoreGraphics
import CoreText
import Foundation
import ImageIO
import LocalOCRCore
import Testing
import UniformTypeIdentifiers

@Suite("Vision + Router Smoke Tests")
struct VisionPipelineSmokeTests {
    @Test("Simple bilingual PNG routes to Vision in < 2s; bordered table PNG routes to MLX Markdown")
    func endToEndVisionAndRouterSmoke() async throws {
        let simpleURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_smoke_simple_\(UUID().uuidString).png")
        let tableURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_smoke_table_\(UUID().uuidString).png")
        defer {
            try? FileManager.default.removeItem(at: simpleURL)
            try? FileManager.default.removeItem(at: tableURL)
        }

        try renderSimpleTextPNG(to: simpleURL)
        try renderTablePNG(to: tableURL)

        let engine = VisionOCREngine()
        await engine.warmup()

        let simpleRes = try await engine.recognize(imageURL: simpleURL)
        let simpleDims = SystemScreenCaptureProvider.readImagePixelDimensions(at: simpleURL)
        let simpleDecision = OCRRouter.decide(
            geometry: ImageGeometry(pixelWidth: simpleDims.width, pixelHeight: simpleDims.height),
            vision: simpleRes,
            mode: .auto
        )
        #expect(!simpleRes.text.isEmpty)
        #expect(simpleRes.elapsedMs < 2000)
        #expect(simpleDecision.useMLX == false)
        #expect(simpleDecision.preferMarkdown == false)

        let tableRes = try await engine.recognize(imageURL: tableURL)
        let tableDims = SystemScreenCaptureProvider.readImagePixelDimensions(at: tableURL)
        let tableDecision = OCRRouter.decide(
            geometry: ImageGeometry(pixelWidth: tableDims.width, pixelHeight: tableDims.height),
            vision: tableRes,
            mode: .auto
        )
        #expect(!tableRes.text.isEmpty)
        #expect(tableDecision.useMLX == true)
        #expect(tableDecision.preferMarkdown == true)
    }

    private func renderSimpleTextPNG(to url: URL) throws {
        try renderPNG(width: 720, height: 180, to: url) { ctx in
            drawText("本地 OCR 快速识别测试", x: 36, y: 105, size: 26, in: ctx)
            drawText("Fast Apple Vision test line.", x: 36, y: 45, size: 26, in: ctx)
        }
    }

    private func renderTablePNG(to url: URL) throws {
        try renderPNG(width: 840, height: 340, to: url) { ctx in
            let rows = [
                ["Engine", "Latency", "Format"],
                ["Vision", "85 ms", "Plain Text"],
                ["MLX-VLM", "1.6 s", "Markdown"],
                ["Whisper", "3.2 s", "SRT Sub"],
            ]
            let marginX: CGFloat = 30
            let marginY: CGFloat = 30
            let tableW: CGFloat = 780
            let rowH: CGFloat = 68
            let colW: CGFloat = tableW / 3.0

            ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.setLineWidth(2)
            for r in 0...rows.count {
                let y = marginY + CGFloat(r) * rowH
                ctx.move(to: CGPoint(x: marginX, y: y))
                ctx.addLine(to: CGPoint(x: marginX + tableW, y: y))
                ctx.strokePath()
            }
            for c in 0...3 {
                let x = marginX + CGFloat(c) * colW
                ctx.move(to: CGPoint(x: x, y: marginY))
                ctx.addLine(to: CGPoint(x: x, y: marginY + CGFloat(rows.count) * rowH))
                ctx.strokePath()
            }

            for (rIdx, row) in rows.enumerated() {
                let y = marginY + CGFloat(rows.count - 1 - rIdx) * rowH + 22
                for (cIdx, cell) in row.enumerated() {
                    let x = marginX + CGFloat(cIdx) * colW + 18
                    drawText(cell, x: x, y: y, size: 22, in: ctx)
                }
            }
        }
    }

    private func drawText(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, in ctx: CGContext) {
        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, size, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            kCTFontAttributeName as NSAttributedString.Key: font,
            kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(red: 0, green: 0, blue: 0, alpha: 1),
        ]
        let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, ctx)
    }

    private func renderPNG(width: Int, height: Int, to url: URL, draw: (CGContext) -> Void) throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "SmokeTest", code: 1)
        }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(ctx)
        guard let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "SmokeTest", code: 2)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "SmokeTest", code: 3)
        }
    }
}
