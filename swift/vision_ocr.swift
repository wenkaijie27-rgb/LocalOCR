import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

struct LineResult: Codable {
    let text: String
    let confidence: Float
    let bbox: [Double] // [x, y, width, height] normalized 0...1 top-left origin
}

struct StreamLineResult: Codable {
    let text: String
    let confidence: Float
    let bbox: [Double] // [y0, x0, y1, x1] normalized 0...1000 top-left origin
    let is_vertical: Bool
}

struct StreamBlockResult: Codable {
    let text: String
    let bbox: [Double] // [y0, x0, y1, x1] normalized 0...1000 top-left origin
    let is_vertical: Bool
    let line_count: Int
}

struct StreamPageEvent: Codable {
    let event: String
    let page: Int
    let total_pages: Int
    let width: Int
    let height: Int
    let text: String
    let lines: [StreamLineResult]
    let blocks: [StreamBlockResult]
    let is_vertical: Bool
    let table_count: Int
    let needs_mlx: Bool
    let routing_reason: String
    let elapsed_sec: Double
}

struct PageResult: Codable {
    let page: Int
    let text: String
    let is_vertical: Bool
    let lines: [LineResult]
}

struct DocumentResult: Codable {
    let file: String
    let engine: String
    let elapsed_sec: Double
    let pages: [PageResult]
}

struct Config {
    var inputs: [String] = []
    var languages: [String] = []
    var autoDetectLanguage: Bool = true
    var level: VNRequestTextRecognitionLevel = .accurate
    var dpi: CGFloat = 180.0
    var jsonOutput: Bool = false
    var streamPages: Bool = false
    var pdfInfo: Bool = false
    var renderPDF: Bool = false
    var renderOutDir: String? = nil
    var renderFormat: String = "png"
    var renderPage: Int? = nil
    var renderPrefix: String = "page"
    var outPath: String? = nil
    var recursive: Bool = false
    var cpuOnly: Bool = false
}

func printUsage() {
    let msg = """
    用法: vision-ocr <图片/PDF/目录...> [选项]

    选项:
      --lang <list>       识别语言，逗号分隔 (默认: auto 自动检测；可传 zh-Hans,zh-Hant,ja-JP,en-US)
      --level <mode>      识别精度: accurate (默认) | fast
      --dpi <num>         PDF 渲染 DPI (默认: 180)
      --json              输出结构化 JSON（含坐标与置信度）
      --stream-pages      按页流式输出 JSON Lines（含竖排日文与表格/公式/多列检测）
      --out <path>        输出文件路径（不指定则输出到标准输出）
      --recursive         输入为目录时递归扫描
      --pdf-info          仅输出 PDF 页数
      --render-pdf        使用原生 PDFKit 将 PDF 渲染为图片（替代 poppler）
      --out-dir <dir>     --render-pdf 输出目录
      --format <jpg|png>  --render-pdf 图片格式 (默认: png)
      --page <num>        --render-pdf 仅渲染指定页 (1-based)
      --prefix <name>     --render-pdf 输出文件名前缀 (默认: page)
      --cpu-only          强制仅使用 CPU 运算（禁用 ANE/GPU）
      -h, --help          显示帮助
    """
    FileHandle.standardError.write(Data((msg + "\n").utf8))
}

func parseArgs() -> Config? {
    var cfg = Config()
    let args = Array(CommandLine.arguments.dropFirst())
    if args.isEmpty {
        printUsage()
        return nil
    }
    var i = 0
    while i < args.count {
        let arg = args[i]
        switch arg {
        case "-h", "--help":
            printUsage()
            return nil
        case "--lang":
            i += 1
            guard i < args.count else { fputs("缺少 --lang 参数\n", stderr); return nil }
            let val = args[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if val.lowercased() == "auto" {
                cfg.languages = []
                cfg.autoDetectLanguage = true
            } else {
                cfg.languages = val.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                cfg.autoDetectLanguage = false
            }
        case "--level":
            i += 1
            guard i < args.count else { fputs("缺少 --level 参数\n", stderr); return nil }
            let val = args[i].lowercased()
            if val == "fast" {
                cfg.level = .fast
            } else if val == "accurate" {
                cfg.level = .accurate
            } else {
                fputs("无效 --level: \(val) (应为 accurate 或 fast)\n", stderr)
                return nil
            }
        case "--dpi":
            i += 1
            guard i < args.count, let d = Double(args[i]), d > 0 else {
                fputs("无效 --dpi 参数\n", stderr)
                return nil
            }
            cfg.dpi = CGFloat(d)
        case "--json":
            cfg.jsonOutput = true
        case "--stream-pages":
            cfg.streamPages = true
        case "--out":
            i += 1
            guard i < args.count else { fputs("缺少 --out 参数\n", stderr); return nil }
            cfg.outPath = args[i]
        case "--recursive":
            cfg.recursive = true
        case "--pdf-info":
            cfg.pdfInfo = true
        case "--render-pdf":
            cfg.renderPDF = true
        case "--out-dir":
            i += 1
            guard i < args.count else { fputs("缺少 --out-dir 参数\n", stderr); return nil }
            cfg.renderOutDir = args[i]
        case "--format":
            i += 1
            guard i < args.count else { fputs("缺少 --format 参数\n", stderr); return nil }
            let fmt = args[i].lowercased()
            cfg.renderFormat = (fmt == "jpg" || fmt == "jpeg") ? "jpg" : "png"
        case "--page":
            i += 1
            guard i < args.count, let p = Int(args[i]), p >= 1 else { fputs("无效 --page 参数\n", stderr); return nil }
            cfg.renderPage = p
        case "--prefix":
            i += 1
            guard i < args.count else { fputs("缺少 --prefix 参数\n", stderr); return nil }
            cfg.renderPrefix = args[i]
        case "--cpu-only":
            cfg.cpuOnly = true
        default:
            if arg.hasPrefix("-") {
                fputs("未知参数: \(arg)\n", stderr)
                return nil
            }
            cfg.inputs.append(arg)
        }
        i += 1
    }
    if cfg.inputs.isEmpty {
        fputs("未指定输入文件\n", stderr)
        return nil
    }
    return cfg
}

let supportedImageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "heif", "tif", "tiff", "bmp", "gif"]

func collectFiles(inputs: [String], recursive: Bool) -> [URL] {
    let fm = FileManager.default
    var urls: [URL] = []
    for raw in inputs {
        let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            fputs("警告: 文件不存在，已跳过: \(url.path)\n", stderr)
            continue
        }
        if !isDir.boolValue {
            urls.append(url)
        } else {
            let options: FileManager.DirectoryEnumerationOptions = recursive ? [.skipsHiddenFiles] : [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: options) {
                var dirFiles: [URL] = []
                for case let item as URL in enumerator {
                    let ext = item.pathExtension.lowercased()
                    if ext == "pdf" || supportedImageExts.contains(ext) {
                        dirFiles.append(item)
                    }
                }
                dirFiles.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                urls.append(contentsOf: dirFiles)
            }
        }
    }
    return urls
}

struct InternalLine {
    let text: String
    let confidence: Float
    let minX: Double
    let maxX: Double
    let minY: Double // top-left [0, 1]
    let maxY: Double

    var midX: Double { (minX + maxX) * 0.5 }
    var midY: Double { (minY + maxY) * 0.5 }
    var width: Double { max(0.0, maxX - minX) }
    var height: Double { max(0.0, maxY - minY) }
}

func containsCJKOrKana(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
        let v = scalar.value
        if (0x3040...0x30FF).contains(v) || (0x4E00...0x9FFF).contains(v) || (0x31F0...0x31FF).contains(v) {
            return true
        }
    }
    return false
}

func containsJapaneseKana(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
        let v = scalar.value
        if (0x3040...0x30FF).contains(v) || (0xFF66...0xFF9F).contains(v) {
            return true
        }
    }
    return false
}

func isVerticalLine(_ line: InternalLine) -> Bool {
    let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, containsCJKOrKana(trimmed) else { return false }
    let w = max(0.002, line.width)
    let h = line.height
    return (h > w * 1.35 && trimmed.count >= 2) || (h > w * 1.55)
}

func isVerticalPage(_ lines: [InternalLine]) -> Bool {
    guard !lines.isEmpty else { return false }
    var verticalChars = 0
    var totalChars = 0
    var hasKana = false
    for line in lines {
        let count = line.text.trimmingCharacters(in: .whitespacesAndNewlines).count
        totalChars += count
        if containsJapaneseKana(line.text) { hasKana = true }
        if isVerticalLine(line) {
            verticalChars += count
        }
    }
    guard totalChars > 0 else { return false }
    let ratio = Double(verticalChars) / Double(totalChars)
    return ratio >= 0.45 && (hasKana || verticalChars >= 6)
}

func verticalOverlap(_ a: InternalLine, _ b: InternalLine) -> Double {
    let inter = min(a.maxY, b.maxY) - max(a.minY, b.minY)
    guard inter > 0 else { return 0 }
    let minH = max(0.001, min(a.height, b.height))
    return inter / minH
}

func horizontalOverlap(_ a: InternalLine, _ b: InternalLine) -> Double {
    let inter = min(a.maxX, b.maxX) - max(a.minX, b.minX)
    guard inter > 0 else { return 0 }
    let minW = max(0.001, min(a.width, b.width))
    return inter / minW
}

func sortVerticalClusterColumns(_ cluster: [InternalLine]) -> [InternalLine] {
    guard cluster.count > 1 else { return cluster }
    let sortedX = cluster.sorted { $0.midX > $1.midX }
    var columns: [[InternalLine]] = []
    for item in sortedX {
        if var last = columns.last, let anchor = last.first {
            let tol = max(0.012, max(anchor.width, item.width) * 0.65)
            if abs(anchor.midX - item.midX) <= tol {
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

func buildBlocksAndReadingOrder(_ lines: [InternalLine]) -> (text: String, blocks: [StreamBlockResult], isVertical: Bool) {
    guard !lines.isEmpty else { return ("", [], false) }

    if isVerticalPage(lines) {
        var clusters: [[InternalLine]] = []
        var visited = [Bool](repeating: false, count: lines.count)

        for i in 0..<lines.count where !visited[i] {
            var queue = [i]
            visited[i] = true
            var comp: [InternalLine] = []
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
            clusters.append(sortVerticalClusterColumns(comp))
        }

        // Sort blocks by top-to-bottom bands, then Right-to-Left within each band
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

        let blocks: [StreamBlockResult] = sortedClusters.map { comp in
            let minY = comp.map(\.minY).min() ?? 0
            let minX = comp.map(\.minX).min() ?? 0
            let maxY = comp.map(\.maxY).max() ?? 0
            let maxX = comp.map(\.maxX).max() ?? 0
            let joined = comp.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.joined()
            return StreamBlockResult(
                text: joined,
                bbox: [
                    (minY * 10000).rounded() / 10.0,
                    (minX * 10000).rounded() / 10.0,
                    (maxY * 10000).rounded() / 10.0,
                    (maxX * 10000).rounded() / 10.0,
                ],
                is_vertical: true,
                line_count: comp.count
            )
        }
        return (blocks.map(\.text).joined(separator: "\n"), blocks, true)
    }

    // Horizontal reading order + paragraph block grouping
    let sortedByY = lines.sorted { $0.midY < $1.midY }
    var rows: [[InternalLine]] = []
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
    let orderedRows = rows.map { $0.sorted { $0.minX < $1.minX } }
    let fullText = orderedRows.map { $0.map(\.text).joined(separator: " ") }.joined(separator: "\n")

    // Build paragraph blocks from ordered lines (split on wide horizontal column gaps inside rows or big vertical gaps)
    var lineSeq: [InternalLine] = []
    for row in orderedRows {
        var segText = row[0].text
        var minX = row[0].minX
        var maxX = row[0].maxX
        var minY = row[0].minY
        var maxY = row[0].maxY
        var confSum = row[0].confidence
        var count = 1

        for next in row.dropFirst() {
            if next.minX - maxX > 0.06 {
                lineSeq.append(InternalLine(text: segText, confidence: confSum / Float(count), minX: minX, maxX: maxX, minY: minY, maxY: maxY))
                segText = next.text
                minX = next.minX
                maxX = next.maxX
                minY = next.minY
                maxY = next.maxY
                confSum = next.confidence
                count = 1
            } else {
                segText += " " + next.text
                maxX = max(maxX, next.maxX)
                minY = min(minY, next.minY)
                maxY = max(maxY, next.maxY)
                confSum += next.confidence
                count += 1
            }
        }
        lineSeq.append(InternalLine(text: segText, confidence: confSum / Float(count), minX: minX, maxX: maxX, minY: minY, maxY: maxY))
    }

    var blocksAccum: [[InternalLine]] = []
    for seg in lineSeq {
        var attached = false
        for idx in stride(from: blocksAccum.count - 1, through: max(0, blocksAccum.count - 4), by: -1) {
            guard let prev = blocksAccum[idx].last else { continue }
            let vGap = seg.minY - prev.maxY
            let maxLineH = max(0.01, max(prev.height, seg.height))
            let sameBand = vGap >= -maxLineH * 0.4 && vGap <= maxLineH * 1.45
            let hOverlap = horizontalOverlap(prev, seg) >= 0.20 || abs(prev.minX - seg.minX) <= 0.04
            if sameBand && hOverlap {
                blocksAccum[idx].append(seg)
                attached = true
                break
            }
        }
        if !attached {
            blocksAccum.append([seg])
        }
    }

    let blocks: [StreamBlockResult] = blocksAccum.map { grp in
        let minY = grp.map(\.minY).min() ?? 0
        let minX = grp.map(\.minX).min() ?? 0
        let maxY = grp.map(\.maxY).max() ?? 0
        let maxX = grp.map(\.maxX).max() ?? 0
        let hasCJK = grp.contains { containsCJKOrKana($0.text) }
        let textJoined = grp.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: hasCJK ? "" : " ")
        return StreamBlockResult(
            text: textJoined,
            bbox: [
                (minY * 10000).rounded() / 10.0,
                (minX * 10000).rounded() / 10.0,
                (maxY * 10000).rounded() / 10.0,
                (maxX * 10000).rounded() / 10.0,
            ],
            is_vertical: false,
            line_count: grp.count
        )
    }

    return (fullText, blocks, false)
}

func recognizeWithDocumentRequestSync(_ cgImage: CGImage, config: Config) throws -> (text: String, lines: [InternalLine], blocks: [StreamBlockResult], isVertical: Bool, tableCount: Int) {
    if config.cpuOnly {
        let (text, lines, blocks, isVert) = try recognizeWithVNTextRequest(cgImage, config: config)
        return (text, lines, blocks, isVert, 0)
    }
    if #available(macOS 26.0, *), config.level == .accurate {
        final class Box: @unchecked Sendable {
            var result: Result<(String, [InternalLine], Int), Error>?
        }
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                var docReq = RecognizeDocumentsRequest()
                docReq.textRecognitionOptions.useLanguageCorrection = true
                docReq.barcodeDetectionOptions.enabled = false
                if config.autoDetectLanguage {
                    docReq.textRecognitionOptions.automaticallyDetectLanguage = true
                    docReq.textRecognitionOptions.recognitionLanguages = [
                        Locale.Language(identifier: "zh-Hans"),
                        Locale.Language(identifier: "zh-Hant"),
                        Locale.Language(identifier: "ja-JP"),
                        Locale.Language(identifier: "en-US"),
                        Locale.Language(identifier: "ko-KR"),
                    ]
                } else if !config.languages.isEmpty {
                    docReq.textRecognitionOptions.recognitionLanguages = config.languages.map { Locale.Language(identifier: $0) }
                }
                let observations = try await docReq.perform(on: cgImage)
                if let doc = observations.first?.document {
                    let lines: [InternalLine] = doc.text.lines.map { obs in
                        let r = obs.boundingBox.verticallyFlipped().cgRect
                        return InternalLine(
                            text: obs.transcript,
                            confidence: obs.confidence,
                            minX: Double(r.minX),
                            maxX: Double(r.maxX),
                            minY: Double(r.minY),
                            maxY: Double(r.maxY)
                        )
                    }
                    let transcript = doc.text.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                    box.result = .success((transcript, lines, doc.tables.count))
                } else {
                    box.result = .success(("", [], 0))
                }
            } catch {
                box.result = .failure(error)
            }
            sem.signal()
        }
        sem.wait()
        if let res = box.result {
            let (transcript, lines, tables) = try res.get()
            if !transcript.isEmpty || !lines.isEmpty {
                let (orderedText, blocks, isVert) = buildBlocksAndReadingOrder(lines)
                let finalText = (isVert || transcript.isEmpty) ? orderedText : transcript
                return (finalText, lines, blocks, isVert, tables)
            }
        }
    }

    let (text, lines, blocks, isVert) = try recognizeWithVNTextRequest(cgImage, config: config)
    return (text, lines, blocks, isVert, 0)
}

func recognizeWithVNTextRequest(_ cgImage: CGImage, config: Config) throws -> (String, [InternalLine], [StreamBlockResult], Bool) {
    var capturedLines: [InternalLine] = []
    var capturedError: Error? = nil

    let request = VNRecognizeTextRequest { req, err in
        if let err = err {
            capturedError = err
            return
        }
        guard let observations = req.results as? [VNRecognizedTextObservation] else { return }
        for obs in observations {
            guard let top = obs.topCandidates(1).first else { continue }
            let box = obs.boundingBox
            let minY = max(0.0, 1.0 - Double(box.maxY))
            let maxY = max(minY, 1.0 - Double(box.minY))
            capturedLines.append(InternalLine(
                text: top.string,
                confidence: top.confidence,
                minX: Double(box.minX),
                maxX: Double(box.maxX),
                minY: minY,
                maxY: maxY
            ))
        }
    }

    request.recognitionLevel = config.level
    request.usesLanguageCorrection = true
    request.usesCPUOnly = config.cpuOnly
    if #available(macOS 13.0, *) {
        request.automaticallyDetectsLanguage = config.autoDetectLanguage
    }
    if !config.autoDetectLanguage && !config.languages.isEmpty {
        request.recognitionLanguages = config.languages
    } else {
        request.recognitionLanguages = ["en-US", "zh-Hans", "zh-Hant", "ja-JP", "ko-KR"]
    }

    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    try handler.perform([request])
    if let err = capturedError {
        throw err
    }

    let (orderedText, blocks, isVert) = buildBlocksAndReadingOrder(capturedLines)
    return (orderedText, capturedLines, blocks, isVert)
}

let mathSymbols: Set<Character> = Set("∑∫√≈≠≤≥±×÷∂∞αβγθλμσΔπ∈∉∀∃⇒⇔⊂⊆∪∩")

func detectComplexity(text: String, lines: [InternalLine], tableCount: Int, isVertical: Bool) -> (needsMLX: Bool, reason: String) {
    if tableCount > 0 {
        return (true, "表格 (\(tableCount))")
    }

    let mathCount = text.reduce(0) { $0 + (mathSymbols.contains($1) ? 1 : 0) }
    if mathCount >= 4 || text.contains("\\frac") || text.contains("^{") || text.contains("_{") {
        return (true, "公式/符号")
    }

    // Vertical Japanese / manga layouts naturally arrange columns across X; skip horizontal table heuristic
    if !isVertical {
        let sortedByY = lines.sorted { $0.midY < $1.midY }
        var rows: [[InternalLine]] = []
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

        var multiSegRows: [[InternalLine]] = []
        var threePlusSeg = 0
        var lastCountedMaxY = -1.0
        for row in rows {
            let sorted = row.sorted { $0.minX < $1.minX }
            guard sorted.count >= 2 else { continue }
            var segs: [InternalLine] = [sorted[0]]
            for item in sorted.dropFirst() {
                if item.minX - segs[segs.count - 1].maxX > 0.08 {
                    segs.append(item)
                }
            }
            if segs.count >= 2 {
                let rowMinY = segs.map(\.minY).min() ?? 0
                let rowMaxY = segs.map(\.maxY).max() ?? 0
                let rowH = max(0.005, rowMaxY - rowMinY)
                // Skip tightly wrapped lines inside speech bubbles / paragraphs (near-zero inter-line gap)
                if lastCountedMaxY >= 0 && (rowMinY - lastCountedMaxY) < rowH * 0.22 {
                    continue
                }
                lastCountedMaxY = rowMaxY
                multiSegRows.append(segs)
                if segs.count >= 3 { threePlusSeg += 1 }
            }
        }
        if multiSegRows.count >= 3 {
            // Cluster segment X-starts into tight left-aligned columns (<= 0.012 rejects jagged centered bubbles)
            let starts = multiSegRows.flatMap { $0.map(\.minX) }.sorted()
            var clusters: [(center: Double, count: Int, minVal: Double, maxVal: Double)] = []
            for x in starts {
                if let last = clusters.last, abs(x - last.center) <= 0.012 {
                    let nextCount = last.count + 1
                    let nextCenter = (last.center * Double(last.count) + x) / Double(nextCount)
                    clusters[clusters.count - 1] = (nextCenter, nextCount, min(last.minVal, x), max(last.maxVal, x))
                } else {
                    clusters.append((x, 1, x, x))
                }
            }
            let totalStarts = max(1, starts.count)
            let strongCols = clusters.filter { $0.count >= 3 }
            let strongHits = strongCols.reduce(0) { $0 + $1.count }
            if strongCols.count >= 3 && Double(strongHits) / Double(totalStarts) >= 0.65 && threePlusSeg >= 2 {
                return (true, "多列表格")
            }
            if strongCols.count >= 2 && Double(strongHits) / Double(totalStarts) >= 0.75 && multiSegRows.count >= 4 {
                return (true, "多列对齐")
            }
        }
    }

    if lines.count >= 6 {
        let meanConf = lines.reduce(Float(0)) { $0 + $1.confidence } / Float(lines.count)
        if meanConf > 0 && meanConf < 0.42 {
            return (true, "低置信度")
        }
    }

    return (false, isVertical ? "Vision 竖排" : "Vision")
}

func toLineResults(_ lines: [InternalLine]) -> [LineResult] {
    lines.map { item in
        LineResult(
            text: item.text,
            confidence: item.confidence,
            bbox: [
                (item.minX * 10000).rounded() / 10000,
                (item.minY * 10000).rounded() / 10000,
                ((item.maxX - item.minX) * 10000).rounded() / 10000,
                ((item.maxY - item.minY) * 10000).rounded() / 10000,
            ]
        )
    }
}

func toStreamLineResults(_ lines: [InternalLine]) -> [StreamLineResult] {
    lines.map { item in
        StreamLineResult(
            text: item.text,
            confidence: item.confidence,
            bbox: [
                (item.minY * 10000).rounded() / 10.0,
                (item.minX * 10000).rounded() / 10.0,
                (item.maxY * 10000).rounded() / 10.0,
                (item.maxX * 10000).rounded() / 10.0,
            ],
            is_vertical: isVerticalLine(item)
        )
    }
}

func loadCGImage(from url: URL) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

func renderPDFPage(_ page: PDFPage, dpi: CGFloat, maxLongestSide: CGFloat = 2200.0) -> CGImage? {
    let bounds = page.bounds(for: .mediaBox)
    var scale = dpi / 72.0
    let longestPx = max(bounds.width * scale, bounds.height * scale)
    if longestPx > maxLongestSide && longestPx > 1 {
        scale *= (maxLongestSide / longestPx)
    }
    let width = max(1, Int((bounds.width * scale).rounded()))
    let height = max(1, Int((bounds.height * scale).rounded()))

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    ctx.saveGState()
    ctx.scaleBy(x: scale, y: scale)
    ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
    page.draw(with: .mediaBox, to: ctx)
    ctx.restoreGState()

    return ctx.makeImage()
}

func emitJSONLine<T: Encodable>(_ value: T, encoder: JSONEncoder) {
    if let data = try? encoder.encode(value), let str = String(data: data, encoding: .utf8) {
        print(str)
        fflush(stdout)
    }
}

private struct RenderedPageJob: @unchecked Sendable {
    let pageIndex: Int
    let totalPages: Int
    let cgImage: CGImage?
}

private final class BoundedPageQueue: @unchecked Sendable {
    private let cond = NSCondition()
    private var buffer: [RenderedPageJob] = []
    private let capacity: Int
    private var finished = false
    private var aborted = false

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    func enqueue(_ job: RenderedPageJob) -> Bool {
        cond.lock()
        defer { cond.unlock() }
        while buffer.count >= capacity && !aborted {
            cond.wait()
        }
        if aborted { return false }
        buffer.append(job)
        cond.signal()
        return true
    }

    func finish() {
        cond.lock()
        finished = true
        cond.broadcast()
        cond.unlock()
    }

    func abort() {
        cond.lock()
        aborted = true
        finished = true
        buffer.removeAll()
        cond.broadcast()
        cond.unlock()
    }

    func dequeue() -> RenderedPageJob? {
        cond.lock()
        defer { cond.unlock() }
        while buffer.isEmpty && !finished && !aborted {
            cond.wait()
        }
        if aborted || (buffer.isEmpty && finished) {
            return nil
        }
        let job = buffer.removeFirst()
        cond.signal()
        return job
    }
}

func runPDFVisionPipeline(
    doc: PDFDocument,
    config: Config,
    onOrderedEvent: (@Sendable (Int, StreamPageEvent, [InternalLine]) -> Void)? = nil
) throws -> [(StreamPageEvent, [InternalLine])] {
    let total = doc.pageCount
    guard total > 0 else { return [] }

    let encoder = JSONEncoder()
    let workerCount = total <= 1 ? 1 : min(3, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))

    if workerCount == 1 {
        var collected: [(StreamPageEvent, [InternalLine])] = []
        collected.reserveCapacity(total)
        for idx in 0..<total {
            try autoreleasepool {
                let t0 = Date()
                guard let page = doc.page(at: idx), let cgImg = renderPDFPage(page, dpi: config.dpi) else {
                    let evt = StreamPageEvent(
                        event: "page", page: idx + 1, total_pages: total,
                        width: 0, height: 0, text: "", lines: [], blocks: [], is_vertical: false,
                        table_count: 0, needs_mlx: false, routing_reason: "空白页", elapsed_sec: 0
                    )
                    if onOrderedEvent != nil {
                        emitJSONLine(evt, encoder: encoder)
                        onOrderedEvent?(idx, evt, [])
                    } else {
                        collected.append((evt, []))
                    }
                    return
                }
                let (text, lines, blocks, isVert, tables) = try recognizeWithDocumentRequestSync(cgImg, config: config)
                let (needsMLX, reason) = detectComplexity(text: text, lines: lines, tableCount: tables, isVertical: isVert)
                let elapsed = (Date().timeIntervalSince(t0) * 1000).rounded() / 1000
                let evt = StreamPageEvent(
                    event: "page",
                    page: idx + 1,
                    total_pages: total,
                    width: cgImg.width,
                    height: cgImg.height,
                    text: text,
                    lines: toStreamLineResults(lines),
                    blocks: blocks,
                    is_vertical: isVert,
                    table_count: tables,
                    needs_mlx: needsMLX,
                    routing_reason: reason,
                    elapsed_sec: elapsed
                )
                if onOrderedEvent != nil {
                    emitJSONLine(evt, encoder: encoder)
                    onOrderedEvent?(idx, evt, lines)
                } else {
                    collected.append((evt, lines))
                }
            }
        }
        return collected
    }

    let pageQueue = BoundedPageQueue(capacity: 4)
    let stateLock = NSLock()
    var readyMap: [Int: (StreamPageEvent, [InternalLine])] = [:]
    var allResults: [Int: (StreamPageEvent, [InternalLine])] = [:]
    var nextEmitIdx = 0
    var capturedError: Error? = nil

    // Single-thread producer guarantees PDFKit PDFPage thread-safety while capping memory at 4 rendered pages
    let producerGroup = DispatchGroup()
    producerGroup.enter()
    DispatchQueue.global(qos: .userInitiated).async {
        defer {
            pageQueue.finish()
            producerGroup.leave()
        }
        for idx in 0..<total {
            let stop: Bool = stateLock.withLock { capturedError != nil }
            if stop { break }
            let cgImg: CGImage? = autoreleasepool {
                guard let page = doc.page(at: idx) else { return nil }
                return renderPDFPage(page, dpi: config.dpi)
            }
            if !pageQueue.enqueue(RenderedPageJob(pageIndex: idx, totalPages: total, cgImage: cgImg)) {
                break
            }
        }
    }

    let workerGroup = DispatchGroup()
    for _ in 0..<workerCount {
        workerGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { workerGroup.leave() }
            while let job = pageQueue.dequeue() {
                let shouldAbort = stateLock.withLock { capturedError != nil }
                if shouldAbort { break }
                autoreleasepool {
                    do {
                        let idx = job.pageIndex
                        let evt: StreamPageEvent
                        let rawLines: [InternalLine]
                        if let cgImg = job.cgImage {
                            let t0 = Date()
                            let (text, lines, blocks, isVert, tables) = try recognizeWithDocumentRequestSync(cgImg, config: config)
                            let (needsMLX, reason) = detectComplexity(text: text, lines: lines, tableCount: tables, isVertical: isVert)
                            let elapsed = (Date().timeIntervalSince(t0) * 1000).rounded() / 1000
                            evt = StreamPageEvent(
                                event: "page",
                                page: idx + 1,
                                total_pages: job.totalPages,
                                width: cgImg.width,
                                height: cgImg.height,
                                text: text,
                                lines: toStreamLineResults(lines),
                                blocks: blocks,
                                is_vertical: isVert,
                                table_count: tables,
                                needs_mlx: needsMLX,
                                routing_reason: reason,
                                elapsed_sec: elapsed
                            )
                            rawLines = lines
                        } else {
                            evt = StreamPageEvent(
                                event: "page", page: idx + 1, total_pages: job.totalPages,
                                width: 0, height: 0, text: "", lines: [], blocks: [], is_vertical: false,
                                table_count: 0, needs_mlx: false, routing_reason: "空白页", elapsed_sec: 0
                            )
                            rawLines = []
                        }

                        var orderedToEmit: [(Int, StreamPageEvent, [InternalLine])] = []
                        stateLock.lock()
                        if onOrderedEvent != nil {
                            readyMap[idx] = (evt, rawLines)
                            while let ready = readyMap.removeValue(forKey: nextEmitIdx) {
                                orderedToEmit.append((nextEmitIdx, ready.0, ready.1))
                                nextEmitIdx += 1
                            }
                        } else {
                            allResults[idx] = (evt, rawLines)
                        }
                        stateLock.unlock()

                        if let cb = onOrderedEvent, !orderedToEmit.isEmpty {
                            for (eIdx, eEvt, eLines) in orderedToEmit {
                                emitJSONLine(eEvt, encoder: encoder)
                                cb(eIdx, eEvt, eLines)
                            }
                        }
                    } catch {
                        stateLock.withLock {
                            if capturedError == nil { capturedError = error }
                        }
                        pageQueue.abort()
                    }
                }
            }
        }
    }

    workerGroup.wait()
    producerGroup.wait()

    if let err = capturedError {
        throw err
    }

    if onOrderedEvent != nil {
        return []
    }
    return (0..<total).compactMap { allResults[$0] }
}

func streamFile(_ url: URL, config: Config) throws {
    let encoder = JSONEncoder()
    let ext = url.pathExtension.lowercased()

    if ext == "pdf" {
        guard let doc = PDFDocument(url: url) else {
            throw NSError(domain: "vision-ocr", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法打开 PDF: \(url.path)"])
        }
        _ = try runPDFVisionPipeline(doc: doc, config: config) { _, _, _ in }
    } else {
        let t0 = Date()
        guard let cgImg = loadCGImage(from: url) else {
            throw NSError(domain: "vision-ocr", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法读取图片: \(url.path)"])
        }
        let (text, lines, blocks, isVert, tables) = try recognizeWithDocumentRequestSync(cgImg, config: config)
        let (needsMLX, reason) = detectComplexity(text: text, lines: lines, tableCount: tables, isVertical: isVert)
        let elapsed = (Date().timeIntervalSince(t0) * 1000).rounded() / 1000
        let evt = StreamPageEvent(
            event: "page",
            page: 1,
            total_pages: 1,
            width: cgImg.width,
            height: cgImg.height,
            text: text,
            lines: toStreamLineResults(lines),
            blocks: blocks,
            is_vertical: isVert,
            table_count: tables,
            needs_mlx: needsMLX,
            routing_reason: reason,
            elapsed_sec: elapsed
        )
        emitJSONLine(evt, encoder: encoder)
    }
}

func processFile(_ url: URL, config: Config) throws -> DocumentResult {
    let start = Date()
    let ext = url.pathExtension.lowercased()
    var pages: [PageResult] = []

    if ext == "pdf" {
        guard let doc = PDFDocument(url: url) else {
            throw NSError(domain: "vision-ocr", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法打开 PDF: \(url.path)"])
        }
        let ordered = try runPDFVisionPipeline(doc: doc, config: config, onOrderedEvent: nil)
        pages = ordered.map { (evt, rawLines) in
            PageResult(page: evt.page, text: evt.text, is_vertical: evt.is_vertical, lines: toLineResults(rawLines))
        }
    } else {
        guard let cgImg = loadCGImage(from: url) else {
            throw NSError(domain: "vision-ocr", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法读取图片: \(url.path)"])
        }
        let (text, lines, _, isVert, _) = try recognizeWithDocumentRequestSync(cgImg, config: config)
        pages.append(PageResult(page: 1, text: text, is_vertical: isVert, lines: toLineResults(lines)))
    }

    let elapsed = (Date().timeIntervalSince(start) * 1000).rounded() / 1000
    return DocumentResult(
        file: url.path,
        engine: "apple-vision",
        elapsed_sec: elapsed,
        pages: pages
    )
}

func formatText(results: [DocumentResult]) -> String {
    if results.count == 1, let doc = results.first {
        if doc.pages.count == 1 {
            return doc.pages[0].text
        }
        return doc.pages.map { "--- Page \($0.page) ---\n\($0.text)" }.joined(separator: "\n\n")
    }
    return results.map { doc in
        let body = doc.pages.count == 1
            ? doc.pages[0].text
            : doc.pages.map { "--- Page \($0.page) ---\n\($0.text)" }.joined(separator: "\n\n")
        return "=== \(doc.file) ===\n\(body)"
    }.joined(separator: "\n\n")
}

func saveCGImage(_ cgImage: CGImage, to url: URL, format: String) throws {
    let typeID = (format == "jpg") ? UTType.jpeg.identifier : UTType.png.identifier
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, typeID as CFString, 1, nil) else {
        throw NSError(domain: "vision-ocr", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法创建输出图像: \(url.path)"])
    }
    let props: CFDictionary? = (format == "jpg")
        ? ([kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        : nil
    CGImageDestinationAddImage(dest, cgImage, props)
    if !CGImageDestinationFinalize(dest) {
        throw NSError(domain: "vision-ocr", code: 4, userInfo: [NSLocalizedDescriptionKey: "图像编码写入失败: \(url.path)"])
    }
}

func runPDFInfo(_ url: URL) throws {
    guard let doc = PDFDocument(url: url) else {
        throw NSError(domain: "vision-ocr", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法打开 PDF: \(url.path)"])
    }
    print(doc.pageCount)
}

func runRenderPDF(_ url: URL, config: Config) throws {
    guard let doc = PDFDocument(url: url) else {
        throw NSError(domain: "vision-ocr", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法打开 PDF: \(url.path)"])
    }
    let total = doc.pageCount
    guard total > 0 else { return }
    let outDirPath = (config.renderOutDir ?? FileManager.default.currentDirectoryPath)
    let outDir = URL(fileURLWithPath: (outDirPath as NSString).expandingTildeInPath, isDirectory: true)
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

    let ext = (config.renderFormat == "jpg") ? "jpg" : "png"
    let padWidth = max(2, String(total).count)
    let indices: [Int]
    if let singlePage = config.renderPage {
        guard singlePage >= 1 && singlePage <= total else {
            throw NSError(domain: "vision-ocr", code: 5, userInfo: [NSLocalizedDescriptionKey: "页码越界: \(singlePage) / \(total)"])
        }
        indices = [singlePage - 1]
    } else {
        indices = Array(0..<total)
    }

    for idx in indices {
        try autoreleasepool {
            guard let page = doc.page(at: idx),
                  let cgImg = renderPDFPage(page, dpi: config.dpi, maxLongestSide: 4200.0) else {
                throw NSError(domain: "vision-ocr", code: 6, userInfo: [NSLocalizedDescriptionKey: "渲染第 \(idx + 1) 页失败"])
            }
            let numStr = String(format: "%0\(padWidth)d", idx + 1)
            let outURL = outDir.appendingPathComponent("\(config.renderPrefix)-\(numStr).\(ext)")
            try saveCGImage(cgImg, to: outURL, format: ext)
        }
    }
}

guard let config = parseArgs() else {
    exit(1)
}

let files = collectFiles(inputs: config.inputs, recursive: config.recursive)
if files.isEmpty {
    fputs("未找到可识别的图片或 PDF 文件\n", stderr)
    exit(1)
}

if config.pdfInfo {
    do {
        try runPDFInfo(files[0])
        exit(0)
    } catch {
        fputs("处理失败 (\(files[0].path)): \(error.localizedDescription)\n", stderr)
        exit(2)
    }
}

if config.renderPDF {
    do {
        try runRenderPDF(files[0], config: config)
        exit(0)
    } catch {
        fputs("处理失败 (\(files[0].path)): \(error.localizedDescription)\n", stderr)
        exit(2)
    }
}

if config.streamPages {
    for url in files {
        do {
            try streamFile(url, config: config)
        } catch {
            fputs("处理失败 (\(url.path)): \(error.localizedDescription)\n", stderr)
            exit(2)
        }
    }
    exit(0)
}

var results: [DocumentResult] = []
for url in files {
    do {
        let res = try processFile(url, config: config)
        results.append(res)
    } catch {
        fputs("处理失败 (\(url.path)): \(error.localizedDescription)\n", stderr)
        exit(2)
    }
}

let outputString: String
if config.jsonOutput {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let payload: Data
    if results.count == 1 {
        payload = try encoder.encode(results[0])
    } else {
        payload = try encoder.encode(results)
    }
    outputString = String(data: payload, encoding: .utf8) ?? "{}"
} else {
    outputString = formatText(results: results)
}

if let outPath = config.outPath {
    let outURL = URL(fileURLWithPath: (outPath as NSString).expandingTildeInPath)
    try outputString.write(to: outURL, atomically: true, encoding: .utf8)
} else {
    print(outputString)
}
