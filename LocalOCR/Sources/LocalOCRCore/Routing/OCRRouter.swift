import Foundation

public struct ImageGeometry: Sendable, Equatable {
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(pixelWidth: Int, pixelHeight: Int) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public struct RoutingDecision: Sendable, Equatable {
    public let useMLX: Bool
    public let preferMarkdown: Bool
    public let reasons: [String]

    public init(useMLX: Bool, preferMarkdown: Bool, reasons: [String]) {
        self.useMLX = useMLX
        self.preferMarkdown = preferMarkdown
        self.reasons = reasons
    }
}

public enum OCRRouter {
    private static let mathSymbols: Set<Character> = Set("∑∫√≈≠≤≥±×÷∂∞αβγθλμσΔπ∈∉∀∃⇒⇔⊂⊆∪∩")

    public static func decide(
        geometry: ImageGeometry,
        vision: VisionAnalysisResult,
        mode: RoutingMode
    ) -> RoutingDecision {
        switch mode {
        case .visionOnly:
            return RoutingDecision(useMLX: false, preferMarkdown: false, reasons: [L10n.now("手动模式：仅 Vision", "Set to Vision only")])
        case .alwaysMLX:
            return RoutingDecision(useMLX: true, preferMarkdown: true, reasons: [L10n.now("手动模式：始终 MLX", "Set to always use MLX")])
        case .auto:
            return decideAuto(geometry: geometry, vision: vision)
        }
    }

    private static func decideAuto(
        geometry: ImageGeometry,
        vision: VisionAnalysisResult
    ) -> RoutingDecision {
        let text = vision.text
        let lines = vision.lines
        let charCount = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
        let lineCount = lines.count

        var cjkCount = 0
        var latinCount = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3000...0x303F).contains(v) {
                cjkCount += 1
            } else if (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) {
                latinCount += 1
            }
        }
        let isMixedBilingual = cjkCount >= 12 && latinCount >= 20

        let meanConfidence: Float
        let lowConfidenceRatio: Double
        if lines.isEmpty {
            meanConfidence = 1.0
            lowConfidenceRatio = 0.0
        } else {
            let total = lines.reduce(Float(0)) { $0 + $1.confidence }
            meanConfidence = total / Float(lines.count)
            let lowCount = lines.filter { $0.confidence < 0.78 }.count
            lowConfidenceRatio = Double(lowCount) / Double(lines.count)
        }

        let rows = clusterIntoRows(lines)
        let hasMultiColumnGrid = vision.isVerticalJapanese ? false : detectMultiColumnGrid(rows: rows)
        let hasFormulaSignals = detectFormulaSignals(text: text, rows: rows)

        // L0 Fast Bypass for narrow single-line UI strips
        if geometry.pixelHeight > 0,
           geometry.pixelHeight < 120,
           Double(geometry.pixelWidth) / Double(max(1, geometry.pixelHeight)) > 4.0,
           vision.tableCount == 0,
           lineCount <= 2,
           meanConfidence >= 0.85,
           !hasFormulaSignals {
            return RoutingDecision(
                useMLX: false,
                preferMarkdown: false,
                reasons: [L10n.now("极窄单行截图 · Vision 秒出", "Single-line capture · Vision")]
            )
        }

        var reasons: [String] = []
        var preferMarkdown = false

        if vision.tableCount > 0 {
            reasons.append(L10n.now("检测到表格 (\(vision.tableCount))", "Tables found (\(vision.tableCount))"))
            preferMarkdown = true
        }
        if hasMultiColumnGrid {
            reasons.append(L10n.now("检测到多列/表格对齐结构", "Columns or table-like layout"))
            preferMarkdown = true
        }
        if hasFormulaSignals {
            reasons.append(L10n.now("检测到公式/符号密集区", "Many formulas or symbols"))
            preferMarkdown = true
        }
        if (charCount >= 220 || lineCount >= 10) && isMixedBilingual {
            reasons.append(L10n.now("大段中英混排 (\(charCount) 字)", "Long mixed Chinese and English (\(charCount) characters)"))
        }
        if charCount >= 400 || lineCount >= 16 || (vision.paragraphCount >= 4 && (vision.hasTitle || vision.listCount > 0)) {
            reasons.append(L10n.now("长文档/结构化排版", "Long, structured document"))
            if vision.hasTitle || vision.listCount > 0 || vision.paragraphCount >= 4 {
                preferMarkdown = true
            }
        }
        if lineCount >= 3 && (meanConfidence < 0.78 || lowConfidenceRatio > 0.25) {
            reasons.append(L10n.now("低置信度文本 (均值 \(Int((meanConfidence * 100).rounded()))%)", "Low confidence (average \(Int((meanConfidence * 100).rounded()))%)"))
        }

        if reasons.isEmpty {
            return RoutingDecision(
                useMLX: false,
                preferMarkdown: false,
                reasons: [L10n.now("普通文字 · 系统识别", "Plain text · Vision")]
            )
        }
        return RoutingDecision(
            useMLX: true,
            preferMarkdown: preferMarkdown,
            reasons: reasons
        )
    }

    private static func clusterIntoRows(_ lines: [VisionLine]) -> [[VisionLine]] {
        guard !lines.isEmpty else { return [] }
        let sortedByY = lines.sorted { $0.midY < $1.midY }
        var rows: [[VisionLine]] = []
        for item in sortedByY {
            if var lastRow = rows.last, let anchor = lastRow.first {
                let threshold = max(0.005, min(anchor.height, item.height) * 0.55)
                if abs(anchor.midY - item.midY) <= threshold {
                    lastRow.append(item)
                    rows[rows.count - 1] = lastRow
                    continue
                }
            }
            rows.append([item])
        }
        return rows.map { $0.sorted { $0.minX < $1.minX } }
    }

    private static func detectMultiColumnGrid(rows: [[VisionLine]]) -> Bool {
        var multiSegRows: [[VisionLine]] = []
        var threePlusSegRowCount = 0
        var lastCountedMaxY = -1.0

        for row in rows {
            guard row.count >= 2 else { continue }
            var segments: [VisionLine] = [row[0]]
            for item in row.dropFirst() {
                let prev = segments[segments.count - 1]
                if item.minX - prev.maxX > 0.06 {
                    segments.append(item)
                }
            }
            if segments.count >= 2 {
                let rowMinY = segments.map(\.minY).min() ?? 0
                let rowMaxY = segments.map(\.maxY).max() ?? 0
                let rowH = max(0.005, rowMaxY - rowMinY)
                if lastCountedMaxY >= 0 && (rowMinY - lastCountedMaxY) < rowH * 0.22 {
                    continue
                }
                lastCountedMaxY = rowMaxY
                multiSegRows.append(segments)
                if segments.count >= 3 {
                    threePlusSegRowCount += 1
                }
            }
        }

        guard multiSegRows.count >= 3 else { return false }

        // Cluster X-starts into tight left-aligned columns (<= 0.012 rejects jagged centered bubbles)
        let allStarts = multiSegRows.flatMap { $0.map(\.minX) }.sorted()
        var clusters: [(center: Double, count: Int)] = []
        for x in allStarts {
            if let last = clusters.last, abs(x - last.center) <= 0.012 {
                let nextCount = last.count + 1
                let nextCenter = (last.center * Double(last.count) + x) / Double(nextCount)
                clusters[clusters.count - 1] = (nextCenter, nextCount)
            } else {
                clusters.append((x, 1))
            }
        }

        let totalStarts = max(1, allStarts.count)
        let strongCols = clusters.filter { $0.count >= 3 }
        let strongHits = strongCols.reduce(0) { $0 + $1.count }
        if strongCols.count >= 3 && Double(strongHits) / Double(totalStarts) >= 0.65 && threePlusSegRowCount >= 2 {
            return true
        }

        return strongCols.count >= 2 && Double(strongHits) / Double(totalStarts) >= 0.75 && multiSegRows.count >= 4
    }

    private static func detectFormulaSignals(text: String, rows: [[VisionLine]]) -> Bool {
        let mathCharCount = text.reduce(0) { count, ch in
            count + (mathSymbols.contains(ch) ? 1 : 0)
        }
        if mathCharCount >= 4 {
            return true
        }
        if text.contains("\\frac") || text.contains("^{") || text.contains("_{") {
            return true
        }

        let fragmentedRows = rows.filter { row in
            guard row.count >= 4 else { return false }
            let shortBoxes = row.filter { $0.text.count <= 4 }.count
            return shortBoxes >= 4
        }
        return fragmentedRows.count >= 4
    }
}
