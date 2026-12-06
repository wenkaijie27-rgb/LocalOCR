import Foundation
import LocalOCRCore
import Testing

@Suite("OCRRouter Tests")
struct OCRRouterTests {
    @Test("L0 narrow single-line capture routes to Vision")
    func narrowSingleLineFastBypass() {
        let line = VisionLine(
            text: "Hello World",
            confidence: 0.96,
            minX: 0.05,
            maxX: 0.90,
            minY: 0.2,
            maxY: 0.8
        )
        let vision = VisionAnalysisResult(
            text: "Hello World",
            lines: [line],
            tableCount: 0,
            listCount: 0,
            paragraphCount: 1,
            hasTitle: false,
            elapsedMs: 35
        )
        let decision = OCRRouter.decide(
            geometry: ImageGeometry(pixelWidth: 640, pixelHeight: 80),
            vision: vision,
            mode: .auto
        )
        #expect(decision.useMLX == false)
        #expect(decision.preferMarkdown == false)
    }

    @Test("Short Chinese and English paragraph stays on Vision")
    func shortTextUsesVision() {
        let lines = [
            VisionLine(text: "这是一段简单的中文提示信息。", confidence: 0.95, minX: 0.05, maxX: 0.85, minY: 0.1, maxY: 0.35),
            VisionLine(text: "Press Enter to continue.", confidence: 0.94, minX: 0.05, maxX: 0.65, minY: 0.45, maxY: 0.70),
        ]
        let vision = VisionAnalysisResult(
            text: "这是一段简单的中文提示信息。\nPress Enter to continue.",
            lines: lines,
            tableCount: 0,
            listCount: 0,
            paragraphCount: 2,
            hasTitle: false,
            elapsedMs: 60
        )
        let decision = OCRRouter.decide(
            geometry: ImageGeometry(pixelWidth: 720, pixelHeight: 240),
            vision: vision,
            mode: .auto
        )
        #expect(decision.useMLX == false)
        #expect(decision.preferMarkdown == false)
    }

    @Test("Vision table detection escalates to MLX Markdown")
    func tableDetectedEscalatesToMLX() {
        let line = VisionLine(text: "Name Value", confidence: 0.92, minX: 0.1, maxX: 0.8, minY: 0.1, maxY: 0.2)
        let vision = VisionAnalysisResult(
            text: "Name Value",
            lines: [line],
            tableCount: 1,
            listCount: 0,
            paragraphCount: 1,
            hasTitle: false,
            elapsedMs: 80
        )
        let decision = OCRRouter.decide(
            geometry: ImageGeometry(pixelWidth: 800, pixelHeight: 500),
            vision: vision,
            mode: .auto
        )
        #expect(decision.useMLX == true)
        #expect(decision.preferMarkdown == true)
    }

    @Test("Multi-column aligned boxes escalate to MLX Markdown even when tableCount is 0")
    func multiColumnGridEscalatesToMLX() {
        let lines: [VisionLine] = [
            VisionLine(text: "指标", confidence: 0.95, minX: 0.05, maxX: 0.20, minY: 0.10, maxY: 0.16),
            VisionLine(text: "Vision", confidence: 0.95, minX: 0.40, maxX: 0.55, minY: 0.10, maxY: 0.16),
            VisionLine(text: "MLX", confidence: 0.95, minX: 0.75, maxX: 0.88, minY: 0.10, maxY: 0.16),

            VisionLine(text: "延迟", confidence: 0.95, minX: 0.05, maxX: 0.20, minY: 0.25, maxY: 0.31),
            VisionLine(text: "90ms", confidence: 0.95, minX: 0.40, maxX: 0.55, minY: 0.25, maxY: 0.31),
            VisionLine(text: "1.8s", confidence: 0.95, minX: 0.75, maxX: 0.88, minY: 0.25, maxY: 0.31),

            VisionLine(text: "表格", confidence: 0.95, minX: 0.05, maxX: 0.20, minY: 0.40, maxY: 0.46),
            VisionLine(text: "一般", confidence: 0.95, minX: 0.40, maxX: 0.55, minY: 0.40, maxY: 0.46),
            VisionLine(text: "极佳", confidence: 0.95, minX: 0.75, maxX: 0.88, minY: 0.40, maxY: 0.46),
        ]
        let vision = VisionAnalysisResult(
            text: lines.map(\.text).joined(separator: " "),
            lines: lines,
            tableCount: 0,
            listCount: 0,
            paragraphCount: 1,
            hasTitle: false,
            elapsedMs: 70
        )
        let decision = OCRRouter.decide(
            geometry: ImageGeometry(pixelWidth: 900, pixelHeight: 400),
            vision: vision,
            mode: .auto
        )
        #expect(decision.useMLX == true)
        #expect(decision.preferMarkdown == true)
    }

    @Test("Formula symbols trigger MLX Markdown")
    func formulaSignalsTriggerMLX() {
        let text = "∑_{i=1}^n √(x_i^2 + α) ≤ ∫_0^∞ f(x) dx ≈ π"
        let line = VisionLine(text: text, confidence: 0.88, minX: 0.1, maxX: 0.9, minY: 0.3, maxY: 0.5)
        let vision = VisionAnalysisResult(
            text: text,
            lines: [line],
            tableCount: 0,
            listCount: 0,
            paragraphCount: 1,
            hasTitle: false,
            elapsedMs: 50
        )
        let decision = OCRRouter.decide(
            geometry: ImageGeometry(pixelWidth: 700, pixelHeight: 200),
            vision: vision,
            mode: .auto
        )
        #expect(decision.useMLX == true)
        #expect(decision.preferMarkdown == true)
    }

    @Test("Dense bilingual text triggers MLX")
    func denseBilingualTextTriggersMLX() {
        let cjk = String(repeating: "深度学习模型推理优化与本地部署实践", count: 10)
        let eng = String(repeating: "Apple Silicon Metal GPU Neural Engine ", count: 5)
        let combined = "\(cjk)\n\(eng)"
        let lines = (0..<10).map { idx in
            let y = Double(idx) * 0.08 + 0.05
            return VisionLine(
                text: "深度学习模型推理优化 Apple Silicon \(idx)",
                confidence: 0.93,
                minX: 0.05,
                maxX: 0.90,
                minY: y,
                maxY: y + 0.04
            )
        }
        let vision = VisionAnalysisResult(
            text: combined,
            lines: lines,
            tableCount: 0,
            listCount: 0,
            paragraphCount: 2,
            hasTitle: false,
            elapsedMs: 110
        )
        let decision = OCRRouter.decide(
            geometry: ImageGeometry(pixelWidth: 1000, pixelHeight: 800),
            vision: vision,
            mode: .auto
        )
        #expect(decision.useMLX == true)
    }

    @Test("Low confidence lines trigger MLX")
    func lowConfidenceTriggersMLX() {
        let lines = (0..<4).map { idx in
            let y = Double(idx) * 0.18 + 0.1
            return VisionLine(
                text: "blurry text \(idx)",
                confidence: 0.62,
                minX: 0.1,
                maxX: 0.7,
                minY: y,
                maxY: y + 0.08
            )
        }
        let vision = VisionAnalysisResult(
            text: lines.map(\.text).joined(separator: "\n"),
            lines: lines,
            tableCount: 0,
            listCount: 0,
            paragraphCount: 1,
            hasTitle: false,
            elapsedMs: 90
        )
        let decision = OCRRouter.decide(
            geometry: ImageGeometry(pixelWidth: 600, pixelHeight: 350),
            vision: vision,
            mode: .auto
        )
        #expect(decision.useMLX == true)
    }

    @Test("Manual routing modes override auto heuristics")
    func manualRoutingOverrides() {
        let line = VisionLine(text: "x", confidence: 0.5, minX: 0.1, maxX: 0.2, minY: 0.1, maxY: 0.2)
        let vision = VisionAnalysisResult(
            text: "x",
            lines: [line],
            tableCount: 2,
            listCount: 1,
            paragraphCount: 5,
            hasTitle: true,
            elapsedMs: 40
        )
        let geo = ImageGeometry(pixelWidth: 800, pixelHeight: 800)
        #expect(OCRRouter.decide(geometry: geo, vision: vision, mode: .visionOnly).useMLX == false)
        #expect(OCRRouter.decide(geometry: geo, vision: vision, mode: .alwaysMLX).useMLX == true)
    }

    @Test("Wrapped manga speech bubbles across columns do not false-trigger MLX table routing")
    func mangaBubblesStayOnVision() {
        let lines: [VisionLine] = [
            // Left stacked centered speech bubble lines (nearly zero gap, jittered minX)
            VisionLine(text: "YOU", confidence: 0.96, minX: 0.106, maxX: 0.149, minY: 0.073, maxY: 0.090),
            VisionLine(text: "LIKE IT", confidence: 0.96, minX: 0.093, maxX: 0.161, minY: 0.090, maxY: 0.106),
            VisionLine(text: "BETTER", confidence: 0.96, minX: 0.090, maxX: 0.168, minY: 0.106, maxY: 0.125),
            VisionLine(text: "WITH", confidence: 0.96, minX: 0.102, maxX: 0.155, minY: 0.125, maxY: 0.142),
            VisionLine(text: "CORN.", confidence: 0.96, minX: 0.095, maxX: 0.160, minY: 0.142, maxY: 0.161),
            // Right stacked centered speech bubble at matching Y coordinates
            VisionLine(text: "IF YOU", confidence: 0.96, minX: 0.801, maxX: 0.870, minY: 0.095, maxY: 0.112),
            VisionLine(text: "DON'T LIKE IT", confidence: 0.96, minX: 0.767, maxX: 0.901, minY: 0.114, maxY: 0.128),
            VisionLine(text: "SHOULD I", confidence: 0.96, minX: 0.755, maxX: 0.916, minY: 0.129, maxY: 0.142),
            VisionLine(text: "LEAVE IT OUT?", confidence: 0.96, minX: 0.770, maxX: 0.898, minY: 0.143, maxY: 0.159),
        ]
        let vision = VisionAnalysisResult(
            text: lines.map(\.text).joined(separator: " "),
            lines: lines,
            tableCount: 0,
            listCount: 0,
            paragraphCount: 2,
            hasTitle: false,
            elapsedMs: 55
        )
        let decision = OCRRouter.decide(
            geometry: ImageGeometry(pixelWidth: 980, pixelHeight: 1460),
            vision: vision,
            mode: .auto
        )
        #expect(decision.useMLX == false)
    }

    @Test("Safe output URL keeps filename within APFS 255-byte limit without splitting UTF-8")
    func safeOutputURLTruncatesCleanly() {
        let dir = URL(fileURLWithPath: "/tmp")
        let longStem = String(repeating: "超长文件名测试_ComicVolume_", count: 12)
        let url = TranslationService.safeOutputURL(in: dir, stem: longStem, suffix: "_translated_zh-Hans.pdf")
        let byteLen = url.lastPathComponent.utf8.count
        #expect(byteLen <= 240)
        #expect(url.lastPathComponent.hasSuffix("_translated_zh-Hans.pdf"))
    }
}
