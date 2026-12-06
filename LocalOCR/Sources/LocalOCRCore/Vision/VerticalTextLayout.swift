import Foundation

public enum VerticalTextLayout {
    public static func containsJapaneseKana(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x30FF).contains(v) || (0xFF66...0xFF9F).contains(v) {
                return true
            }
        }
        return false
    }

    public static func containsCJKOrKana(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x30FF).contains(v) || (0x4E00...0x9FFF).contains(v) || (0x31F0...0x31FF).contains(v) {
                return true
            }
        }
        return false
    }

    public static func isVerticalLine(_ line: VisionLine) -> Bool {
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, containsCJKOrKana(trimmed) else { return false }
        let w = max(0.002, line.width)
        let h = line.height
        return (h > w * 1.35 && trimmed.count >= 2) || (h > w * 1.55)
    }

    public static func isVerticalLayout(_ lines: [VisionLine]) -> Bool {
        guard !lines.isEmpty else { return false }
        var verticalChars = 0
        var totalChars = 0
        var hasKana = false
        for line in lines {
            let count = line.text.trimmingCharacters(in: .whitespacesAndNewlines).count
            totalChars += count
            if containsJapaneseKana(line.text) {
                hasKana = true
            }
            if isVerticalLine(line) {
                verticalChars += count
            }
        }
        guard totalChars > 0 else { return false }
        let ratio = Double(verticalChars) / Double(totalChars)
        return ratio >= 0.45 && (hasKana || verticalChars >= 6)
    }

    public static func assembleReadingOrder(_ lines: [VisionLine]) -> (text: String, isVerticalJapanese: Bool) {
        guard !lines.isEmpty else { return ("", false) }

        if isVerticalLayout(lines) {
            let ordered = assembleVerticalMangaOrder(lines)
            return (ordered, true)
        }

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
        let text = rows
            .map { $0.sorted { $0.minX < $1.minX }.map(\.text).joined(separator: " ") }
            .joined(separator: "\n")
        return (text, false)
    }

    private static func verticalOverlap(_ a: VisionLine, _ b: VisionLine) -> Double {
        let inter = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        guard inter > 0 else { return 0 }
        let minH = max(0.001, min(a.height, b.height))
        return inter / minH
    }

    private static func horizontalOverlap(_ a: VisionLine, _ b: VisionLine) -> Double {
        let inter = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        guard inter > 0 else { return 0 }
        let minW = max(0.001, min(a.width, b.width))
        return inter / minW
    }

    private static func assembleVerticalMangaOrder(_ lines: [VisionLine]) -> String {
        var clusters: [[VisionLine]] = []
        var visited = [Bool](repeating: false, count: lines.count)

        for i in 0..<lines.count where !visited[i] {
            var queue = [i]
            visited[i] = true
            var comp: [VisionLine] = []
            var qIdx = 0
            while qIdx < queue.count {
                let cur = lines[queue[qIdx]]
                qIdx += 1
                comp.append(cur)

                for j in 0..<lines.count where !visited[j] {
                    let cand = lines[j]
                    let hGap = max(0.0, max(cand.minX - cur.maxX, cur.minX - cand.maxX))
                    let vGap = max(0.0, max(cand.minY - cur.maxY, cur.minY - cand.maxY))
                    let refW = max(0.012, max(cur.width, cand.width))
                    let sameBubbleSideBySide = verticalOverlap(cur, cand) >= 0.18 && hGap <= refW * 2.1
                    let sameColumnCont = horizontalOverlap(cur, cand) >= 0.35 && vGap <= max(0.02, refW * 1.6)
                    if sameBubbleSideBySide || sameColumnCont {
                        visited[j] = true
                        queue.append(j)
                    }
                }
            }
            clusters.append(sortColumnsRTL(comp))
        }

        let sortedClusters = clusters.sorted { lhs, rhs in
            let lMinY = lhs.map(\.minY).min() ?? 0
            let rMinY = rhs.map(\.minY).min() ?? 0
            let lMaxX = lhs.map(\.maxX).max() ?? 0
            let rMaxX = rhs.map(\.maxX).max() ?? 0
            if abs(lMinY - rMinY) <= 0.14 {
                return lMaxX > rMaxX
            }
            return lMinY < rMinY
        }

        return sortedClusters.map { comp in
            comp.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.joined()
        }.joined(separator: "\n")
    }

    private static func sortColumnsRTL(_ cluster: [VisionLine]) -> [VisionLine] {
        guard cluster.count > 1 else { return cluster }
        let sortedX = cluster.sorted { ($0.minX + $0.maxX) > ($1.minX + $1.maxX) }
        var columns: [[VisionLine]] = []
        for item in sortedX {
            if var last = columns.last, let anchor = last.first {
                let anchorMidX = (anchor.minX + anchor.maxX) * 0.5
                let itemMidX = (item.minX + item.maxX) * 0.5
                let tol = max(0.012, max(anchor.width, item.width) * 0.65)
                if abs(anchorMidX - itemMidX) <= tol {
                    last.append(item)
                    columns[columns.count - 1] = last
                    continue
                }
            }
            columns.append([item])
        }
        return columns.flatMap { col in
            col.sorted { $0.minY < $1.minY }
        }
    }
}
