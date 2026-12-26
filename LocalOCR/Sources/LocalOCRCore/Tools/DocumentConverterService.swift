import AppKit
import Foundation
import Observation
import PDFKit
import WebKit

// MARK: - Output Formats & Options

public enum DocumentOutputFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case md
    case docx
    case epub
    case pdf
    case html
    case txt
    case rtf

    public var id: String { rawValue }
    public var fileExtension: String { rawValue }

    public var shortBadge: String {
        rawValue.uppercased()
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .md: "Markdown (.md)"
        case .docx: "Word (.docx)"
        case .epub: "EPUB (.epub)"
        case .pdf: "PDF (.pdf)"
        case .html: L10n.t("网页 (.html)", "HTML (.html)", lang)
        case .txt: L10n.t("纯文本 (.txt)", "Plain Text (.txt)", lang)
        case .rtf: L10n.t("富文本 (.rtf)", "Rich Text (.rtf)", lang)
        }
    }

    public var supportsTOC: Bool {
        switch self {
        case .pdf, .html, .epub, .docx, .md: true
        case .txt, .rtf: false
        }
    }
}

public enum DocumentPDFEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case nativeWebKit
    case typst

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .nativeWebKit: L10n.t("系统原生排版", "Native WebKit", lang)
        case .typst: L10n.t("Typst 排版引擎", "Typst", lang)
        }
    }
}

public enum DocumentStylePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case print
    case academic
    case notes

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .print: L10n.t("印刷风", "Print", lang)
        case .academic: L10n.t("学术风", "Academic", lang)
        case .notes: L10n.t("笔记风", "Notes", lang)
        }
    }
}

public enum DocumentPaperSize: String, CaseIterable, Identifiable, Codable, Sendable {
    case a4
    case letter
    case mobile

    public var id: String { rawValue }

    public var sizeInPoints: CGSize {
        switch self {
        case .a4: CGSize(width: 595, height: 842)
        case .letter: CGSize(width: 612, height: 792)
        case .mobile: CGSize(width: 420, height: 746)
        }
    }

    public var cssPageSize: String {
        switch self {
        case .a4: "A4"
        case .letter: "letter"
        case .mobile: "148mm 263mm"
        }
    }

    public var typstPaperName: String {
        switch self {
        case .a4: "a4"
        case .letter: "us-letter"
        case .mobile: "a5"
        }
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .a4: "A4"
        case .letter: "Letter"
        case .mobile: L10n.t("移动端", "Mobile", lang)
        }
    }
}

public struct DocumentConversionOptions: Codable, Equatable, Sendable {
    public var outputFormat: DocumentOutputFormat = .pdf
    public var pdfEngine: DocumentPDFEngine = .nativeWebKit
    public var stylePreset: DocumentStylePreset = .print
    public var paperSize: DocumentPaperSize = .a4
    public var fontSizePt: Int = 11
    public var marginMillimeters: Int = 20
    public var includeTOC: Bool = false
    public var tocDepth: Int = 3
    public var extractMedia: Bool = true
    public var useGFM: Bool = true
    public var epubTitle: String = ""
    public var epubAuthor: String = ""
    public var epubCoverPath: String = ""
    public var outputDirectory: String = ""
    // Layer 3 Document Intelligence options
    public var parseFramework: DocumentParseFramework = .auto
    public var skipHeadersFooters: Bool = true
    public var aiPolishLayout: Bool = false
    public var translateMode: DocumentTranslateMode = .off
    public var useCustomTargetLanguage: Bool = false
    public var targetLanguage: TranslationLanguage = .zhHans

    public init() {}

    public var usesStagedLayer3Pipeline: Bool {
        aiPolishLayout
            || translateMode != .off
            || parseFramework == .markitdown
            || parseFramework == .docling
            || parseFramework == .picktypeVLM
    }

    private enum CodingKeys: String, CodingKey {
        case outputFormat, pdfEngine, stylePreset, paperSize, fontSizePt, marginMillimeters
        case includeTOC, tocDepth, extractMedia, useGFM, epubTitle, epubAuthor, epubCoverPath, outputDirectory
        case parseFramework, skipHeadersFooters, aiPolishLayout, translateMode, useCustomTargetLanguage, targetLanguage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        outputFormat = try c.decodeIfPresent(DocumentOutputFormat.self, forKey: .outputFormat) ?? .pdf
        pdfEngine = try c.decodeIfPresent(DocumentPDFEngine.self, forKey: .pdfEngine) ?? .nativeWebKit
        stylePreset = try c.decodeIfPresent(DocumentStylePreset.self, forKey: .stylePreset) ?? .print
        paperSize = try c.decodeIfPresent(DocumentPaperSize.self, forKey: .paperSize) ?? .a4
        fontSizePt = try c.decodeIfPresent(Int.self, forKey: .fontSizePt) ?? 11
        marginMillimeters = try c.decodeIfPresent(Int.self, forKey: .marginMillimeters) ?? 20
        includeTOC = try c.decodeIfPresent(Bool.self, forKey: .includeTOC) ?? false
        tocDepth = try c.decodeIfPresent(Int.self, forKey: .tocDepth) ?? 3
        extractMedia = try c.decodeIfPresent(Bool.self, forKey: .extractMedia) ?? true
        useGFM = try c.decodeIfPresent(Bool.self, forKey: .useGFM) ?? true
        epubTitle = try c.decodeIfPresent(String.self, forKey: .epubTitle) ?? ""
        epubAuthor = try c.decodeIfPresent(String.self, forKey: .epubAuthor) ?? ""
        epubCoverPath = try c.decodeIfPresent(String.self, forKey: .epubCoverPath) ?? ""
        outputDirectory = try c.decodeIfPresent(String.self, forKey: .outputDirectory) ?? ""
        parseFramework = try c.decodeIfPresent(DocumentParseFramework.self, forKey: .parseFramework) ?? .auto
        skipHeadersFooters = try c.decodeIfPresent(Bool.self, forKey: .skipHeadersFooters) ?? true
        aiPolishLayout = try c.decodeIfPresent(Bool.self, forKey: .aiPolishLayout) ?? false
        translateMode = try c.decodeIfPresent(DocumentTranslateMode.self, forKey: .translateMode) ?? .off
        useCustomTargetLanguage = try c.decodeIfPresent(Bool.self, forKey: .useCustomTargetLanguage) ?? false
        targetLanguage = try c.decodeIfPresent(TranslationLanguage.self, forKey: .targetLanguage) ?? .zhHans
    }
}

@MainActor
public struct DocumentConversionRuntimeContext {
    public let settings: AppSettings
    public let isLite: Bool
    public let mlxManager: MLXServerManager?
    public let lexiconStore: LexiconStore?
    public let translationService: TranslationService

    public init(
        settings: AppSettings,
        isLite: Bool,
        mlxManager: MLXServerManager? = nil,
        lexiconStore: LexiconStore? = nil,
        translationService: TranslationService = TranslationService()
    ) {
        self.settings = settings
        self.isLite = isLite
        self.mlxManager = mlxManager
        self.lexiconStore = lexiconStore
        self.translationService = translationService
    }
}

public struct DocumentConversionPreset: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let nameZh: String
    public let nameEn: String
    public let icon: String
    public let isBuiltIn: Bool
    public let options: DocumentConversionOptions

    public func localizedName(_ lang: AppLanguage) -> String {
        L10n.t(nameZh, nameEn, lang)
    }

    public static let builtIn: [DocumentConversionPreset] = {
        func make(
            _ id: String,
            zh: String,
            en: String,
            _ icon: String,
            configure: (inout DocumentConversionOptions) -> Void
        ) -> DocumentConversionPreset {
            var opt = DocumentConversionOptions()
            configure(&opt)
            return DocumentConversionPreset(id: id, nameZh: zh, nameEn: en, icon: icon, isBuiltIn: true, options: opt)
        }
        return [
            make("to-pdf-print", zh: "印刷排版 PDF", en: "Print PDF", "doc.richtext") {
                $0.outputFormat = .pdf
                $0.pdfEngine = .nativeWebKit
                $0.stylePreset = .print
                $0.paperSize = .a4
                $0.includeTOC = false
            },
            make("to-pdf-academic", zh: "学术排版 PDF", en: "Academic PDF", "book.closed") {
                $0.outputFormat = .pdf
                $0.pdfEngine = .nativeWebKit
                $0.stylePreset = .academic
                $0.paperSize = .a4
                $0.includeTOC = true
            },
            make("md-to-docx", zh: "转为 Word", en: "To Word (.docx)", "doc.text") {
                $0.outputFormat = .docx
            },
            make("doc-to-md", zh: "干净 Markdown", en: "Clean Markdown", "chevron.left.forwardslash.chevron.right") {
                $0.outputFormat = .md
                $0.useGFM = true
                $0.extractMedia = true
            },
            make("to-epub", zh: "EPUB 电子书", en: "EPUB eBook", "books.vertical") {
                $0.outputFormat = .epub
                $0.includeTOC = true
                $0.stylePreset = .print
            },
            make("to-html", zh: "独立网页", en: "Standalone HTML", "globe") {
                $0.outputFormat = .html
                $0.stylePreset = .print
            },
            make("pdf-to-md", zh: "PDF 转 Markdown", en: "PDF to Markdown", "doc.viewfinder") {
                $0.outputFormat = .md
                $0.parseFramework = .auto
                $0.skipHeadersFooters = true
                $0.useGFM = true
            },
            make("to-bilingual-epub", zh: "双语对照 EPUB", en: "Bilingual EPUB", "character.book.closed") {
                $0.outputFormat = .epub
                $0.translateMode = .bilingual
                $0.includeTOC = true
                $0.stylePreset = .print
            },
        ]
    }()
}

// MARK: - Routing, Probe & Errors

public enum DocumentRouteKind: String, Equatable, Sendable {
    case pandoc
    case textutil
    case textutilThenPandoc
    case nativeMarkdown
    case nativeMarkdownThenTextutil
    case webKitPDF
    case typstPDF
    case pdfKitText
    case picktypeVLM
    case markitdown
    case docling
    case aiPipeline

    public func badgeLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .pandoc: "Pandoc"
        case .textutil: "textutil"
        case .textutilThenPandoc: "textutil → Pandoc"
        case .nativeMarkdown: L10n.t("内置解析", "Built-in", lang)
        case .nativeMarkdownThenTextutil: L10n.t("内置 → textutil", "Built-in → textutil", lang)
        case .webKitPDF: "WebKit PDF"
        case .typstPDF: "Typst PDF"
        case .pdfKitText: "PDFKit"
        case .picktypeVLM: L10n.t("视觉版面", "Vision Layout", lang)
        case .markitdown: "MarkItDown"
        case .docling: "Docling"
        case .aiPipeline: L10n.t("AI 转换管线", "AI Pipeline", lang)
        }
    }
}

public struct DocumentConversionPlan: Equatable, Sendable {
    public let route: DocumentRouteKind
    public let requiresPandoc: Bool
    public let requiresTypst: Bool

    public init(route: DocumentRouteKind, requiresPandoc: Bool, requiresTypst: Bool) {
        self.route = route
        self.requiresPandoc = requiresPandoc
        self.requiresTypst = requiresTypst
    }
}

public enum DocumentConverterError: LocalizedError, Equatable, Sendable {
    case pandocRequired(sourceExt: String, targetFormat: DocumentOutputFormat)
    case unsupportedInput(String)
    case toolMissing(String)
    case processFailed(tool: String, code: Int32, detail: String)
    case pdfRenderFailed(String)
    case fileWriteFailed(String)
    case cancelled

    public var errorDescription: String? {
        localizedMessage(.zhHans)
    }

    public func localizedMessage(_ lang: AppLanguage) -> String {
        switch self {
        case .pandocRequired(let ext, let target):
            return L10n.t(
                "将 .\(ext) 转为 .\(target.fileExtension) 需要安装 Pandoc（运行 brew install pandoc）",
                "Converting .\(ext) to .\(target.fileExtension) requires Pandoc (run brew install pandoc)",
                lang
            )
        case .unsupportedInput(let ext):
            return L10n.t("不支持的文档格式：.\(ext)", "Unsupported document format: .\(ext)", lang)
        case .toolMissing(let tool):
            return L10n.t("未找到工具：\(tool)", "Tool not found: \(tool)", lang)
        case .processFailed(let tool, let code, let detail):
            let short = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            if short.isEmpty {
                return L10n.t("\(tool) 执行失败（退出码 \(code)）", "\(tool) failed (exit \(code))", lang)
            }
            return L10n.t("\(tool) 失败（\(code)）：\(short)", "\(tool) failed (\(code)): \(short)", lang)
        case .pdfRenderFailed(let reason):
            return L10n.t("PDF 排版渲染失败：\(reason)", "PDF rendering failed: \(reason)", lang)
        case .fileWriteFailed(let reason):
            return L10n.t("写入文件失败：\(reason)", "Failed to write file: \(reason)", lang)
        case .cancelled:
            return L10n.t("已取消", "Cancelled", lang)
        }
    }
}

public struct DocumentProbeInfo: Equatable, Sendable {
    public var fileSizeBytes: Int64
    public var sourceExtension: String
    public var estimatedWordCount: Int?
    public var isPackageBundle: Bool

    public var formattedSize: String {
        if fileSizeBytes > 0 && fileSizeBytes < 1024 {
            return "\(fileSizeBytes) B"
        }
        return MediaProbeInfo.formatBytes(fileSizeBytes)
    }

    public var formattedSummary: String {
        var parts: [String] = [sourceExtension.uppercased(), formattedSize]
        if let wc = estimatedWordCount, wc > 0 {
            parts.append("~\(wc)w")
        }
        return parts.joined(separator: " · ")
    }
}

public enum DocumentConversionItemStatus: Equatable, Sendable {
    case queued
    case converting(stage: String)
    case completed(outputURL: URL, outputSizeBytes: Int64, elapsedMs: Int, route: DocumentRouteKind)
    case failed(String)
    case cancelled

    public var isBusy: Bool {
        if case .converting = self { return true }
        return false
    }

    public var isCompleted: Bool {
        if case .completed = self { return true }
        return false
    }
}

public struct DocumentConversionItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let inputURL: URL
    public var probe: DocumentProbeInfo?
    public var status: DocumentConversionItemStatus
    public var outputURL: URL?

    public init(
        id: UUID = UUID(),
        inputURL: URL,
        probe: DocumentProbeInfo? = nil,
        status: DocumentConversionItemStatus = .queued,
        outputURL: URL? = nil
    ) {
        self.id = id
        self.inputURL = inputURL
        self.probe = probe
        self.status = status
        self.outputURL = outputURL
    }
}

// MARK: - Native WebKit PDF Renderer

@MainActor
final class WebKitPDFRenderer: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var timeoutTask: Task<Void, Never>?

    func renderFileURL(
        _ htmlFileURL: URL,
        readAccessURL: URL,
        outputURL: URL,
        options: DocumentConversionOptions
    ) async throws {
        // Ensure AppKit is initialized (safe no-op in GUI app, required for headless swift test).
        _ = NSApplication.shared

        let paper = options.paperSize.sizeInPoints
        let marginPt = CGFloat(max(8, min(36, options.marginMillimeters))) * 72.0 / 25.4
        let printableWidth = max(240, paper.width - marginPt * 2)
        let printableHeight = max(320, paper.height - marginPt * 2)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: printableWidth, height: printableHeight), configuration: config)
        wv.navigationDelegate = self
        self.webView = wv

        defer {
            timeoutTask?.cancel()
            timeoutTask = nil
            loadContinuation = nil
            wv.navigationDelegate = nil
            wv.stopLoading()
            self.webView = nil
        }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.loadContinuation = cont
            self.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(25))
                guard let self, let pending = self.loadContinuation else { return }
                self.loadContinuation = nil
                pending.resume(throwing: DocumentConverterError.pdfRenderFailed("HTML load timed out"))
            }
            wv.loadFileURL(htmlFileURL, allowingReadAccessTo: readAccessURL)
        }

        // Wait briefly for webfonts and local images to settle.
        try? await Task.sleep(for: .milliseconds(80))

        // Measure total document height and block boundaries for smart page breaks.
        let metrics = await Self.measureLayout(in: wv, fallbackHeight: printableHeight)
        let totalHeight = max(printableHeight, metrics.totalHeight)
        let slices = DocumentConverterService.computePageSlices(
            totalHeight: totalHeight,
            pageHeight: printableHeight,
            blockBounds: metrics.blocks
        )

        // Render full-length vector PDF once via WKWebView.createPDF (zero NSPrintOperation deadlock risk).
        let pdfConfig = WKPDFConfiguration()
        pdfConfig.rect = CGRect(x: 0, y: 0, width: printableWidth, height: totalHeight)
        let sourceData = try await Self.createPDFData(from: wv, config: pdfConfig, timeoutSeconds: 30)
        guard sourceData.count > 100, Self.hasPDFHeader(sourceData) else {
            throw DocumentConverterError.pdfRenderFailed("WebKit returned empty or invalid PDF data")
        }

        // Slice the vector page into exact multi-page PDF sheets with margins.
        try Self.paginateVectorPDF(
            sourceData: sourceData,
            slices: slices,
            paperSize: paper,
            marginPt: marginPt,
            outputURL: outputURL
        )

        guard Self.isValidPDFFile(at: outputURL) else {
            throw DocumentConverterError.pdfRenderFailed("Output file is missing or not a valid PDF")
        }
    }

    private struct MeasuredLayout {
        let totalHeight: CGFloat
        let blocks: [(top: CGFloat, bottom: CGFloat)]
    }

    private static func measureLayout(in webView: WKWebView, fallbackHeight: CGFloat) async -> MeasuredLayout {
        let script = """
        (function() {
          const docH = Math.max(
            document.documentElement ? document.documentElement.scrollHeight : 0,
            document.body ? document.body.scrollHeight : 0,
            document.body ? document.body.getBoundingClientRect().height : 0
          );
          const selectors = 'h1,h2,h3,h4,p,pre,blockquote,table,ul,ol,li,figure,img,hr';
          const nodes = Array.from(document.querySelectorAll(selectors));
          const blocks = [];
          for (const el of nodes) {
            const r = el.getBoundingClientRect();
            const top = r.top + window.scrollY;
            const bottom = r.bottom + window.scrollY;
            if (bottom > top + 1 && bottom <= docH + 4) {
              blocks.push([top, bottom]);
            }
          }
          return { totalHeight: docH, blocks: blocks };
        })();
        """
        return await withCheckedContinuation { cont in
            webView.evaluateJavaScript(script) { value, _ in
                guard let dict = value as? [String: Any] else {
                    cont.resume(returning: MeasuredLayout(totalHeight: fallbackHeight, blocks: []))
                    return
                }
                let rawH = (dict["totalHeight"] as? NSNumber)?.doubleValue ?? Double(fallbackHeight)
                var parsedBlocks: [(top: CGFloat, bottom: CGFloat)] = []
                if let rawBlocks = dict["blocks"] as? [[NSNumber]] {
                    parsedBlocks.reserveCapacity(rawBlocks.count)
                    for pair in rawBlocks where pair.count >= 2 {
                        parsedBlocks.append((top: CGFloat(pair[0].doubleValue), bottom: CGFloat(pair[1].doubleValue)))
                    }
                }
                cont.resume(returning: MeasuredLayout(totalHeight: CGFloat(max(Double(fallbackHeight), rawH)), blocks: parsedBlocks))
            }
        }
    }

    private static func createPDFData(
        from webView: WKWebView,
        config: WKPDFConfiguration,
        timeoutSeconds: Double
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            var resumed = false
            let timer = Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                guard !resumed else { return }
                resumed = true
                cont.resume(throwing: DocumentConverterError.pdfRenderFailed("WebKit createPDF timed out"))
            }
            webView.createPDF(configuration: config) { result in
                timer.cancel()
                guard !resumed else { return }
                resumed = true
                cont.resume(with: result)
            }
        }
    }

    private static func paginateVectorPDF(
        sourceData: Data,
        slices: [(top: CGFloat, height: CGFloat)],
        paperSize: CGSize,
        marginPt: CGFloat,
        outputURL: URL
    ) throws {
        guard let provider = CGDataProvider(data: sourceData as CFData),
              let srcDoc = CGPDFDocument(provider),
              let srcPage = srcDoc.page(at: 1) else {
            throw DocumentConverterError.pdfRenderFailed("Unable to read generated vector PDF")
        }

        let sourceRect = srcPage.getBoxRect(.mediaBox)
        let printableWidth = max(1, paperSize.width - marginPt * 2)
        let printableHeight = max(1, paperSize.height - marginPt * 2)
        let scale = min(1.0, printableWidth / max(1, sourceRect.width))

        var mediaBox = CGRect(origin: .zero, size: paperSize)
        guard let ctx = CGContext(outputURL as CFURL, mediaBox: &mediaBox, nil) else {
            throw DocumentConverterError.pdfRenderFailed("Unable to create destination PDF context")
        }

        let effectiveSlices: [(top: CGFloat, height: CGFloat)] = slices.isEmpty
            ? [(top: 0, height: min(printableHeight / max(0.01, scale), max(1, sourceRect.height)))]
            : slices

        for slice in effectiveSlices {
            let maxSourceH = max(1, sourceRect.height - slice.top)
            let clampedSliceH = max(1, min(slice.height, maxSourceH, printableHeight / max(0.01, scale)))
            let scaledSliceH = clampedSliceH * scale

            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(mediaBox)

            let clipRect = CGRect(
                x: marginPt,
                y: paperSize.height - marginPt - scaledSliceH,
                width: printableWidth,
                height: scaledSliceH
            )
            ctx.saveGState()
            ctx.clip(to: clipRect)
            ctx.translateBy(
                x: marginPt - sourceRect.origin.x * scale,
                y: (paperSize.height - marginPt) - (sourceRect.height - slice.top) * scale - sourceRect.origin.y * scale
            )
            if scale != 1.0 {
                ctx.scaleBy(x: scale, y: scale)
            }
            ctx.drawPDFPage(srcPage)
            ctx.restoreGState()
            ctx.endPDFPage()
        }

        ctx.closePDF()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let pending = loadContinuation {
            loadContinuation = nil
            pending.resume()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let pending = loadContinuation {
            loadContinuation = nil
            pending.resume(throwing: DocumentConverterError.pdfRenderFailed(error.localizedDescription))
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let pending = loadContinuation {
            loadContinuation = nil
            pending.resume(throwing: DocumentConverterError.pdfRenderFailed(error.localizedDescription))
        }
    }

    private static func hasPDFHeader(_ data: Data) -> Bool {
        data.starts(with: Data("%PDF".utf8))
    }

    private static func isValidPDFFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 5)) ?? Data()
        return hasPDFHeader(header)
    }
}

// MARK: - DocumentConverterService

@MainActor
@Observable
public final class DocumentConverterService {
    public nonisolated static let supportedInputExtensions: Set<String> = [
        "md", "markdown", "txt", "docx", "doc", "rtf", "rtfd", "html", "htm", "epub", "tex",
        "pdf", "pptx", "xlsx"
    ]

    public nonisolated static let globalAutoRouteExtensions: Set<String> =
        supportedInputExtensions.subtracting(["pdf"])

    public nonisolated static let textutilSupportedInputExtensions: Set<String> = [
        "txt", "rtf", "rtfd", "html", "htm", "doc", "docx"
    ]

    public nonisolated static let textutilSupportedOutputFormats: Set<DocumentOutputFormat> = [
        .txt, .rtf, .html, .docx
    ]

    public nonisolated static let textutilExecutablePath = "/usr/bin/textutil"
    private static let customPresetsDefaultsKey = "localocr.documentCustomPresets"

    public private(set) var items: [DocumentConversionItem] = []
    public private(set) var isRunning = false
    public private(set) var pandocPath: String?
    public private(set) var typstPath: String?
    public private(set) var textutilPath: String?
    public private(set) var isPythonVenvAvailable = false
    public private(set) var isMarkItDownAvailable = false
    public private(set) var isDoclingAvailable = false
    public private(set) var installingFramework: DocumentParseFramework? = nil
    public private(set) var frameworkInstallMessage: String? = nil
    public private(set) var customPresets: [DocumentConversionPreset] = []
    public var telemetry: PipelineTelemetryStore?

    private var runTask: Task<Void, Never>?
    private var activeProcess: Process?
    private var cancelledItemIDs: Set<UUID> = []
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.customPresets = loadCustomPresets()
        refreshToolAvailability()
    }

    public var isPandocAvailable: Bool { pandocPath != nil }
    public var isTypstAvailable: Bool { typstPath != nil }
    public var isTextutilAvailable: Bool { textutilPath != nil }

    public func refreshToolAvailability(ocrBasePath: String? = nil) {
        pandocPath = LocalModelScanner.findExecutable("pandoc")
        typstPath = LocalModelScanner.findExecutable("typst")
        textutilPath = FileManager.default.isExecutableFile(atPath: Self.textutilExecutablePath)
            ? Self.textutilExecutablePath
            : nil

        guard let ocrBasePath, !ocrBasePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        let expanded = (ocrBasePath as NSString).expandingTildeInPath
        let pyURL = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent(".venv/bin/python")
        let scriptURL = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent("doc_parser.py")
        guard FileManager.default.isExecutableFile(atPath: pyURL.path),
              FileManager.default.fileExists(atPath: scriptURL.path) else {
            isPythonVenvAvailable = false
            isMarkItDownAvailable = false
            isDoclingAvailable = false
            return
        }
        isPythonVenvAvailable = true

        Task.detached(priority: .utility) {
            let flags = Self.probePythonFrameworks(pythonPath: pyURL.path, scriptPath: scriptURL.path)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isMarkItDownAvailable = flags.markitdown
                self.isDoclingAvailable = flags.docling
            }
        }
    }

    public func installOptionalFramework(
        _ framework: DocumentParseFramework,
        ocrBasePath: String,
        useChinaMirror: Bool,
        lang: AppLanguage
    ) {
        guard framework == .markitdown || framework == .docling else { return }
        guard installingFramework == nil else { return }

        let expanded = (ocrBasePath as NSString).expandingTildeInPath
        let pipURL = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent(".venv/bin/pip")
        guard FileManager.default.isExecutableFile(atPath: pipURL.path) else {
            frameworkInstallMessage = L10n.t("未找到运行环境 pip，请先完成基础环境配置", "Python pip not found; run environment setup first", lang)
            return
        }

        let packageName = framework.rawValue
        installingFramework = framework
        frameworkInstallMessage = L10n.t("正在安装 \(framework.localizedLabel(lang))…", "Installing \(framework.localizedLabel(lang))…", lang)

        var args = ["install", "--upgrade", packageName]
        if useChinaMirror {
            args.append(contentsOf: ["-i", "https://pypi.tuna.tsinghua.edu.cn/simple"])
        }
        let pipArgs = args

        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await Task.detached(priority: .userInitiated) { () -> (Int32, String) in
                let proc = Process()
                proc.executableURL = pipURL
                proc.arguments = pipArgs
                let errPipe = Pipe()
                proc.standardError = errPipe
                proc.standardOutput = Pipe()
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    return (proc.terminationStatus, String(data: errData, encoding: .utf8) ?? "")
                } catch {
                    return (-1, error.localizedDescription)
                }
            }.value

            self.installingFramework = nil
            if result.0 == 0 {
                self.frameworkInstallMessage = L10n.t("\(framework.localizedLabel(lang)) 已安装", "\(framework.localizedLabel(lang)) installed", lang)
                self.refreshToolAvailability(ocrBasePath: ocrBasePath)
                DiagnosticSessionStore.shared.record(
                    level: .info,
                    domain: .uiUpdatesAndLAN,
                    source: "DocumentConverterService",
                    message: "Installed optional document parser package: \(packageName)"
                )
            } else {
                let shortErr = String(result.1.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
                self.frameworkInstallMessage = L10n.t("安装失败：\(shortErr)", "Install failed: \(shortErr)", lang)
                DiagnosticSessionStore.shared.record(
                    level: .error,
                    domain: .uiUpdatesAndLAN,
                    source: "DocumentConverterService",
                    message: "Failed to install \(packageName) (exit \(result.0)): \(shortErr)"
                )
            }
        }
    }

    private nonisolated static func probePythonFrameworks(
        pythonPath: String,
        scriptPath: String
    ) -> (markitdown: Bool, docling: Bool) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = [scriptPath, "--probe"]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return (false, false) }
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (false, false)
            }
            return (
                markitdown: (obj["markitdown"] as? Bool) ?? false,
                docling: (obj["docling"] as? Bool) ?? false
            )
        } catch {
            return (false, false)
        }
    }

    // MARK: - Pure / Unit-Testable Helpers

    public nonisolated static func collectSupportedInputs(from urls: [URL], includePDF: Bool = true) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        var seen: Set<String> = []
        let allowed = includePDF ? supportedInputExtensions : globalAutoRouteExtensions

        func appendIfValid(_ fileURL: URL) {
            let ext = fileURL.pathExtension.lowercased()
            guard allowed.contains(ext) else { return }
            let std = fileURL.standardizedFileURL.path
            guard !seen.contains(std) else { return }
            seen.insert(std)
            found.append(fileURL)
        }

        for url in urls {
            let ext = url.pathExtension.lowercased()
            // Treat .rtfd bundles as atomic document inputs rather than traversing inside.
            if ext == "rtfd" {
                appendIfValid(url)
                continue
            }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                appendIfValid(url)
                continue
            }
            guard let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let child as URL in enumerator {
                let childExt = child.pathExtension.lowercased()
                if childExt == "rtfd" {
                    appendIfValid(child)
                    enumerator.skipDescendants()
                    continue
                }
                if let vals = try? child.resourceValues(forKeys: [.isRegularFileKey]),
                   vals.isRegularFile == true {
                    appendIfValid(child)
                }
            }
        }
        return found
    }

    public nonisolated static func resolveOutputURL(
        for inputURL: URL,
        options: DocumentConversionOptions,
        suffixOverride: String? = nil
    ) -> URL {
        let fm = FileManager.default
        let targetDir: URL
        let customDir = options.outputDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !customDir.isEmpty {
            targetDir = URL(fileURLWithPath: (customDir as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            targetDir = inputURL.deletingLastPathComponent()
        }
        let stem = inputURL.deletingPathExtension().lastPathComponent
        let ext = options.outputFormat.fileExtension
        let tag = suffixOverride ?? {
            switch options.translateMode {
            case .off: return ""
            case .translatedOnly: return "_\(options.targetLanguage.rawValue)"
            case .bilingual: return "_bilingual"
            }
        }()
        let baseStem = "\(stem)\(tag)"
        var candidate = targetDir.appendingPathComponent("\(baseStem).\(ext)")
        var suffix = 1
        while candidate.standardizedFileURL.path == inputURL.standardizedFileURL.path
            || fm.fileExists(atPath: candidate.path) {
            candidate = targetDir.appendingPathComponent("\(baseStem)_\(suffix).\(ext)")
            suffix += 1
        }
        return candidate
    }

    public nonisolated static func resolvePlan(
        inputExtension rawExt: String,
        options: DocumentConversionOptions,
        hasPandoc: Bool,
        hasTypst: Bool,
        isLite: Bool = false,
        hasMarkItDown: Bool = false,
        hasDocling: Bool = false
    ) -> Result<DocumentConversionPlan, DocumentConverterError> {
        let ext = rawExt.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard supportedInputExtensions.contains(ext) else {
            return .failure(.unsupportedInput(ext))
        }

        // Presentation & spreadsheet inputs require optional Layer 3 frameworks (Full only).
        if ext == "pptx" || ext == "xlsx" {
            guard !isLite else {
                return .failure(.unsupportedInput(ext))
            }
            if options.parseFramework == .docling && hasDocling {
                return .success(DocumentConversionPlan(route: .docling, requiresPandoc: false, requiresTypst: false))
            }
            if options.parseFramework == .markitdown && hasMarkItDown {
                return .success(DocumentConversionPlan(route: .markitdown, requiresPandoc: false, requiresTypst: false))
            }
            if hasMarkItDown {
                return .success(DocumentConversionPlan(route: .markitdown, requiresPandoc: false, requiresTypst: false))
            }
            if hasDocling {
                return .success(DocumentConversionPlan(route: .docling, requiresPandoc: false, requiresTypst: false))
            }
            return .failure(.toolMissing("MarkItDown / Docling"))
        }

        // Explicit optional framework selection on Full.
        if !isLite && options.parseFramework == .markitdown {
            guard hasMarkItDown else { return .failure(.toolMissing("MarkItDown")) }
            return .success(DocumentConversionPlan(route: .markitdown, requiresPandoc: false, requiresTypst: false))
        }
        if !isLite && options.parseFramework == .docling {
            guard hasDocling else { return .failure(.toolMissing("Docling")) }
            return .success(DocumentConversionPlan(route: .docling, requiresPandoc: false, requiresTypst: false))
        }

        // PDF inputs always flow through the staged Markdown pipeline.
        if ext == "pdf" {
            if !isLite && options.parseFramework == .picktypeVLM {
                return .success(DocumentConversionPlan(route: .picktypeVLM, requiresPandoc: false, requiresTypst: false))
            }
            return .success(DocumentConversionPlan(route: .pdfKitText, requiresPandoc: false, requiresTypst: false))
        }

        // AI layout polish or translate-while-converting uses the staged Markdown pipeline.
        if options.aiPolishLayout || options.translateMode != .off {
            return .success(DocumentConversionPlan(route: .aiPipeline, requiresPandoc: false, requiresTypst: false))
        }

        let target = options.outputFormat
        let isLegacyMac = (ext == "doc" || ext == "rtfd")
        let isMarkdown = (ext == "md" || ext == "markdown")
        let isPandocOnlyInput = (ext == "epub" || ext == "tex")

        if target == .pdf {
            if options.pdfEngine == .typst && hasPandoc && hasTypst {
                return .success(DocumentConversionPlan(
                    route: isLegacyMac ? .textutilThenPandoc : .typstPDF,
                    requiresPandoc: true,
                    requiresTypst: true
                ))
            }
            if isPandocOnlyInput && !hasPandoc {
                return .failure(.pandocRequired(sourceExt: ext, targetFormat: .pdf))
            }
            return .success(DocumentConversionPlan(
                route: .webKitPDF,
                requiresPandoc: isPandocOnlyInput,
                requiresTypst: false
            ))
        }

        if isLegacyMac {
            if textutilSupportedOutputFormats.contains(target)
                && !(target == .html && options.includeTOC && hasPandoc) {
                return .success(DocumentConversionPlan(route: .textutil, requiresPandoc: false, requiresTypst: false))
            }
            if hasPandoc {
                return .success(DocumentConversionPlan(route: .textutilThenPandoc, requiresPandoc: true, requiresTypst: false))
            }
            return .failure(.pandocRequired(sourceExt: ext, targetFormat: target))
        }

        if hasPandoc {
            return .success(DocumentConversionPlan(route: .pandoc, requiresPandoc: true, requiresTypst: false))
        }

        // Zero-dependency fallbacks when Pandoc is not installed.
        if isMarkdown {
            switch target {
            case .html, .txt:
                return .success(DocumentConversionPlan(route: .nativeMarkdown, requiresPandoc: false, requiresTypst: false))
            case .docx, .rtf:
                return .success(DocumentConversionPlan(route: .nativeMarkdownThenTextutil, requiresPandoc: false, requiresTypst: false))
            case .md, .epub:
                return .failure(.pandocRequired(sourceExt: ext, targetFormat: target))
            case .pdf:
                return .success(DocumentConversionPlan(route: .webKitPDF, requiresPandoc: false, requiresTypst: false))
            }
        }

        if textutilSupportedInputExtensions.contains(ext) && textutilSupportedOutputFormats.contains(target) {
            return .success(DocumentConversionPlan(route: .textutil, requiresPandoc: false, requiresTypst: false))
        }

        return .failure(.pandocRequired(sourceExt: ext, targetFormat: target))
    }

    public nonisolated static func buildPandocArguments(
        inputURL: URL,
        outputURL: URL,
        inputFormatOverride: String? = nil,
        options: DocumentConversionOptions,
        cssURL: URL? = nil,
        mediaExtractDir: URL? = nil,
        typstPath: String? = nil
    ) -> [String] {
        var args: [String] = [inputURL.path, "-o", outputURL.path]

        if let inputFormatOverride, !inputFormatOverride.isEmpty {
            args.append(contentsOf: ["-f", inputFormatOverride])
        }

        switch options.outputFormat {
        case .md:
            args.append(contentsOf: ["-t", options.useGFM ? "gfm" : "markdown", "--wrap=none"])
            if options.extractMedia, let mediaExtractDir {
                args.append(contentsOf: ["--extract-media", mediaExtractDir.path])
            }
        case .html:
            args.append(contentsOf: ["--standalone", "--embed-resources"])
            if let cssURL {
                args.append(contentsOf: ["--css", cssURL.path])
            }
            if options.extractMedia, let mediaExtractDir {
                args.append(contentsOf: ["--extract-media", mediaExtractDir.path])
            }
        case .epub:
            args.append(contentsOf: ["-t", "epub3", "--standalone"])
            let title = options.epubTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = title.isEmpty ? inputURL.deletingPathExtension().lastPathComponent : title
            args.append(contentsOf: ["--metadata", "title=\(resolvedTitle)"])
            let author = options.epubAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
            if !author.isEmpty {
                args.append(contentsOf: ["--metadata", "author=\(author)"])
            }
            let cover = options.epubCoverPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cover.isEmpty && FileManager.default.fileExists(atPath: (cover as NSString).expandingTildeInPath) {
                args.append(contentsOf: ["--epub-cover-image", (cover as NSString).expandingTildeInPath])
            }
            if let cssURL {
                args.append(contentsOf: ["--css", cssURL.path])
            }
        case .docx, .rtf:
            args.append("--standalone")
        case .txt:
            args.append(contentsOf: ["-t", "plain", "--wrap=none"])
        case .pdf:
            if let typstPath, !typstPath.isEmpty {
                args.append(contentsOf: [
                    "--pdf-engine", typstPath,
                    "-V", "papersize=\(options.paperSize.typstPaperName)",
                    "-V", "margin-x=\(max(8, min(36, options.marginMillimeters)))mm",
                    "-V", "margin-y=\(max(8, min(36, options.marginMillimeters)))mm",
                    "-V", "fontsize=\(max(9, min(16, options.fontSizePt)))pt",
                    "-V", "mainfont=PingFang SC"
                ])
            }
        }

        if options.includeTOC && options.outputFormat.supportsTOC {
            let depth = max(1, min(4, options.tocDepth))
            args.append(contentsOf: ["--toc", "--toc-depth=\(depth)"])
        }

        return args
    }

    public nonisolated static func buildCSS(options: DocumentConversionOptions) -> String {
        let fontSize = max(9, min(16, options.fontSizePt))
        let margin = max(8, min(36, options.marginMillimeters))
        let pageSize = options.paperSize.cssPageSize

        let baseCommon = """
        @page {
            size: \(pageSize);
            margin: \(margin)mm;
        }
        * { box-sizing: border-box; }
        body {
            font-size: \(fontSize)pt;
            color: #1c1c1e;
            background: #ffffff;
            margin: 0;
            padding: 0;
            word-wrap: break-word;
            overflow-wrap: break-word;
        }
        img {
            max-width: 100%;
            height: auto;
            display: block;
            margin: 0.9em auto;
        }
        h1, h2, h3, h4 {
            break-after: avoid;
            page-break-after: avoid;
            line-height: 1.3;
        }
        pre, blockquote, table, figure {
            break-inside: avoid;
            page-break-inside: avoid;
        }
        code {
            font-family: "SF Mono", Menlo, Monaco, monospace;
            font-size: 0.9em;
            background: #f3f4f6;
            padding: 0.1em 0.35em;
            border-radius: 4px;
        }
        pre {
            background: #f5f5f7;
            border: 1px solid #e5e5ea;
            border-radius: 6px;
            padding: 0.8em 1em;
            overflow-x: auto;
            white-space: pre-wrap;
            word-break: break-word;
        }
        pre code {
            background: transparent;
            padding: 0;
        }
        table {
            border-collapse: collapse;
            width: 100%;
            margin: 1em 0;
            font-size: 0.94em;
        }
        th, td {
            border: 1px solid #d1d1d6;
            padding: 0.45em 0.65em;
            text-align: left;
            vertical-align: top;
        }
        th {
            background: #f2f2f7;
            font-weight: 600;
        }
        a { color: #0055cc; text-decoration: none; }
        hr { border: none; border-top: 1px solid #d1d1d6; margin: 1.5em 0; }
        #TOC, nav#TOC {
            border: 1px solid #e5e5ea;
            background: #fafafa;
            padding: 0.8em 1.2em;
            border-radius: 6px;
            margin-bottom: 1.5em;
        }
        """

        switch options.stylePreset {
        case .print:
            return baseCommon + """
            body {
                font-family: "Songti SC", "STSong", Georgia, "Noto Serif CJK SC", serif;
                line-height: 1.72;
                text-align: justify;
            }
            h1 { font-size: 1.85em; border-bottom: 1px solid #d1d1d6; padding-bottom: 0.3em; margin: 0.8em 0 0.6em; }
            h2 { font-size: 1.4em; margin: 1.2em 0 0.5em; }
            h3 { font-size: 1.15em; margin: 1em 0 0.4em; }
            p { margin: 0.65em 0; }
            blockquote {
                border-left: 3px solid #8e8e93;
                margin: 0.9em 0;
                padding: 0.25em 0 0.25em 1em;
                color: #48484a;
            }
            """
        case .academic:
            return baseCommon + """
            body {
                font-family: "Times New Roman", "Songti SC", "STSong", serif;
                line-height: 1.55;
                text-align: justify;
            }
            h1 { font-size: 1.6em; text-align: center; margin: 0.6em 0 0.7em; }
            h2 { font-size: 1.25em; margin: 1.1em 0 0.4em; }
            h3 { font-size: 1.08em; margin: 0.9em 0 0.3em; font-weight: 600; }
            p { margin: 0.5em 0; }
            th, td { border-left: none; border-right: none; border-top: 1px solid #3a3a3c; border-bottom: 1px solid #c7c7cc; }
            blockquote {
                border-left: 2px solid #3a3a3c;
                margin: 0.8em 1em;
                padding: 0.2em 0.9em;
                color: #3a3a3c;
                font-style: italic;
            }
            """
        case .notes:
            return baseCommon + """
            body {
                font-family: -apple-system, "PingFang SC", "SF Pro Text", "Helvetica Neue", sans-serif;
                line-height: 1.65;
            }
            h1 { font-size: 1.75em; font-weight: 700; margin: 0.6em 0 0.5em; }
            h2 { font-size: 1.32em; font-weight: 600; margin: 1.1em 0 0.4em; color: #1d1d1f; }
            h3 { font-size: 1.1em; font-weight: 600; margin: 0.9em 0 0.3em; color: #3a3a3c; }
            p { margin: 0.55em 0; }
            blockquote {
                border-left: 4px solid #e0a800;
                background: #fffbeb;
                margin: 0.85em 0;
                padding: 0.55em 0.9em;
                border-radius: 0 6px 6px 0;
                color: #3a3a3c;
            }
            """
        }
    }

    public nonisolated static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    public nonisolated static func wrapHTMLDocument(bodyHTML: String, title: String, css: String) -> String {
        let escapedTitle = escapeHTML(title)
        return """
        <!DOCTYPE html>
        <html lang="zh-Hans">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escapedTitle)</title>
        <style>
        \(css)
        </style>
        </head>
        <body>
        \(bodyHTML)
        </body>
        </html>
        """
    }

    /// Lightweight pure-Swift Markdown → HTML fragment converter used when Pandoc is unavailable.
    public nonisolated static func fallbackMarkdownToHTML(_ markdown: String, title: String) -> String {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var htmlLines: [String] = []
        var inCodeBlock = false
        var codeBuffer: [String] = []
        var inUL = false
        var inOL = false

        func closeLists() {
            if inUL { htmlLines.append("</ul>"); inUL = false }
            if inOL { htmlLines.append("</ol>"); inOL = false }
        }

        func formatInline(_ raw: String) -> String {
            var s = escapeHTML(raw)
            // Inline code first using simple split/replace
            s = replaceRegex(s, pattern: "`([^`]+)`", template: "<code>$1</code>")
            // Links [label](url)
            s = replaceRegex(s, pattern: "\\[([^\\]]+)\\]\\(([^)\\s]+)\\)", template: "<a href=\"$2\">$1</a>")
            // Bold **text**
            s = replaceRegex(s, pattern: "\\*\\*([^*]+)\\*\\*", template: "<strong>$1</strong>")
            // Italic *text*
            s = replaceRegex(s, pattern: "(?<!\\*)\\*([^*]+)\\*(?!\\*)", template: "<em>$1</em>")
            return s
        }

        for line in lines {
            if line.hasPrefix("```") {
                if inCodeBlock {
                    htmlLines.append("<pre><code>\(escapeHTML(codeBuffer.joined(separator: "\n")))</code></pre>")
                    codeBuffer.removeAll()
                    inCodeBlock = false
                } else {
                    closeLists()
                    inCodeBlock = true
                }
                continue
            }
            if inCodeBlock {
                codeBuffer.append(line)
                continue
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                closeLists()
                continue
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                closeLists()
                htmlLines.append("<hr>")
                continue
            }
            if let match = trimmed.range(of: #"^(#{1,6})\s+(.+)$"#, options: .regularExpression) {
                closeLists()
                let content = String(trimmed[match])
                let level = content.prefix(while: { $0 == "#" }).count
                let headingText = content.dropFirst(level).trimmingCharacters(in: .whitespaces)
                htmlLines.append("<h\(level)>\(formatInline(headingText))</h\(level)>")
                continue
            }
            if trimmed.hasPrefix("> ") || trimmed == ">" {
                closeLists()
                let quoteText = trimmed.hasPrefix("> ") ? String(trimmed.dropFirst(2)) : ""
                htmlLines.append("<blockquote><p>\(formatInline(quoteText))</p></blockquote>")
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                if inOL { htmlLines.append("</ol>"); inOL = false }
                if !inUL { htmlLines.append("<ul>"); inUL = true }
                htmlLines.append("<li>\(formatInline(String(trimmed.dropFirst(2))))</li>")
                continue
            }
            if let olRange = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                if inUL { htmlLines.append("</ul>"); inUL = false }
                if !inOL { htmlLines.append("<ol>"); inOL = true }
                htmlLines.append("<li>\(formatInline(String(trimmed[olRange.upperBound...])))</li>")
                continue
            }
            closeLists()
            htmlLines.append("<p>\(formatInline(trimmed))</p>")
        }

        if inCodeBlock && !codeBuffer.isEmpty {
            htmlLines.append("<pre><code>\(escapeHTML(codeBuffer.joined(separator: "\n")))</code></pre>")
        }
        closeLists()

        if htmlLines.isEmpty {
            return "<p>\(escapeHTML(title))</p>"
        }
        return htmlLines.joined(separator: "\n")
    }

    private nonisolated static func replaceRegex(_ input: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: template)
    }

    /// Computes smart vertical page slices snapping breaks before blocks that would otherwise straddle a boundary.
    public nonisolated static func computePageSlices(
        totalHeight: CGFloat,
        pageHeight: CGFloat,
        blockBounds: [(top: CGFloat, bottom: CGFloat)]
    ) -> [(top: CGFloat, height: CGFloat)] {
        let safeTotal = max(1, totalHeight)
        let safePage = max(1, pageHeight)
        guard safeTotal > safePage + 1 else {
            return [(top: 0, height: safeTotal)]
        }

        let sortedBlocks = blockBounds
            .filter { $0.bottom > $0.top + 1 && $0.top >= 0 && $0.top < safeTotal }
            .sorted { $0.top == $1.top ? $0.bottom < $1.bottom : $0.top < $1.top }

        var slices: [(top: CGFloat, height: CGFloat)] = []
        var cursor: CGFloat = 0

        while cursor < safeTotal - 0.5 {
            let maxEnd = min(safeTotal, cursor + safePage)
            if maxEnd >= safeTotal - 0.5 {
                slices.append((top: cursor, height: safeTotal - cursor))
                break
            }

            var breakY = maxEnd
            let minAcceptableBreak = cursor + safePage * 0.45

            // Find the earliest straddling block whose height fits within one page and starts after minAcceptableBreak.
            var bestCandidate: CGFloat? = nil
            for block in sortedBlocks {
                if block.top < maxEnd && block.bottom > maxEnd {
                    let blockHeight = block.bottom - block.top
                    if blockHeight <= safePage * 0.95 && block.top >= minAcceptableBreak {
                        if bestCandidate == nil || block.top < bestCandidate! {
                            bestCandidate = block.top
                        }
                    }
                }
            }
            if let candidate = bestCandidate {
                breakY = candidate
            }

            let height = max(1, breakY - cursor)
            slices.append((top: cursor, height: height))
            cursor = breakY
        }

        return slices
    }

    /// Standalone entry point used by both service execution and smoke tests.
    public static func renderHTMLFileToPDF(
        htmlFileURL: URL,
        readAccessURL: URL,
        outputURL: URL,
        options: DocumentConversionOptions
    ) async throws {
        let renderer = WebKitPDFRenderer()
        try await renderer.renderFileURL(
            htmlFileURL,
            readAccessURL: readAccessURL,
            outputURL: outputURL,
            options: options
        )
    }

    // MARK: - Queue Management

    public func addInputs(_ urls: [URL]) {
        let collected = Self.collectSupportedInputs(from: urls)
        appendCollectedInputs(collected)
    }

    public func addInputsAsync(_ urls: [URL], onComplete: (@MainActor () -> Void)? = nil) {
        guard !urls.isEmpty else {
            onComplete?()
            return
        }
        let hasDirectoryOrBundle = urls.contains { url in
            if url.pathExtension.lowercased() == "rtfd" { return true }
            return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        if !hasDirectoryOrBundle {
            addInputs(urls)
            onComplete?()
            return
        }
        Task.detached(priority: .userInitiated) {
            let collected = Self.collectSupportedInputs(from: urls)
            let probed = collected.map { url in (url, Self.probeFile(at: url)) }
            await MainActor.run { [weak self] in
                self?.appendCollectedInputs(probed)
                onComplete?()
            }
        }
    }

    private func appendCollectedInputs(_ collected: [URL]) {
        guard !collected.isEmpty else { return }
        let existingPaths = Set(items.map { $0.inputURL.standardizedFileURL.path })
        var addedIDs: [(UUID, URL)] = []
        for url in collected {
            let std = url.standardizedFileURL.path
            guard !existingPaths.contains(std) else { continue }
            let item = DocumentConversionItem(inputURL: url)
            items.append(item)
            addedIDs.append((item.id, url))
        }
        for (id, url) in addedIDs {
            Task.detached(priority: .utility) {
                let info = Self.probeFile(at: url)
                await MainActor.run { [weak self] in
                    guard let self, let idx = self.items.firstIndex(where: { $0.id == id }) else { return }
                    self.items[idx].probe = info
                }
            }
        }
    }

    private func appendCollectedInputs(_ probed: [(URL, DocumentProbeInfo?)]) {
        guard !probed.isEmpty else { return }
        let existingPaths = Set(items.map { $0.inputURL.standardizedFileURL.path })
        for (url, info) in probed {
            let std = url.standardizedFileURL.path
            guard !existingPaths.contains(std) else { continue }
            var item = DocumentConversionItem(inputURL: url)
            item.probe = info
            items.append(item)
        }
    }

    public func removeItem(id: UUID) {
        if isRunning, let idx = items.firstIndex(where: { $0.id == id }), items[idx].status.isBusy {
            cancelItem(id: id)
        }
        items.removeAll { $0.id == id }
    }

    public func clearCompleted() {
        items.removeAll { $0.status.isCompleted }
    }

    public func clearAll() {
        cancelAll()
        items.removeAll()
    }

    public func cancelItem(id: UUID) {
        cancelledItemIDs.insert(id)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            if items[idx].status.isBusy {
                activeProcess?.terminate()
            }
            if !items[idx].status.isCompleted {
                items[idx].status = .cancelled
            }
        }
    }

    public func cancelAll() {
        for item in items where !item.status.isCompleted {
            cancelledItemIDs.insert(item.id)
        }
        activeProcess?.terminate()
        runTask?.cancel()
        for idx in items.indices where !items[idx].status.isCompleted {
            items[idx].status = .cancelled
        }
        isRunning = false
    }

    public func shutdownSynchronously() {
        activeProcess?.terminate()
        runTask?.cancel()
        activeProcess = nil
        isRunning = false
    }

    // MARK: - Presets

    public func saveCustomPreset(name: String, options: DocumentConversionOptions) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = DocumentConversionPreset(
            id: "custom-\(UUID().uuidString.prefix(8))",
            nameZh: trimmed,
            nameEn: trimmed,
            icon: "bookmark.fill",
            isBuiltIn: false,
            options: options
        )
        customPresets.append(preset)
        persistCustomPresets()
    }

    public func deleteCustomPreset(id: String) {
        customPresets.removeAll { $0.id == id }
        persistCustomPresets()
    }

    private func loadCustomPresets() -> [DocumentConversionPreset] {
        guard let data = defaults.data(forKey: Self.customPresetsDefaultsKey),
              let decoded = try? JSONDecoder().decode([DocumentConversionPreset].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persistCustomPresets() {
        if let data = try? JSONEncoder().encode(customPresets) {
            defaults.set(data, forKey: Self.customPresetsDefaultsKey)
        }
    }

    // MARK: - Batch Conversion Execution

    public func startConversion(
        options: DocumentConversionOptions,
        context: DocumentConversionRuntimeContext? = nil,
        lang: AppLanguage = .zhHans,
        playSound: Bool = true
    ) {
        guard !isRunning else { return }
        let isLite = context?.isLite ?? false
        let ocrBasePath = isLite ? nil : context?.settings.ocrBasePath
        refreshToolAvailability(ocrBasePath: ocrBasePath)

        let pendingIDs = items.compactMap { item -> UUID? in
            switch item.status {
            case .queued, .failed, .cancelled: item.id
            default: nil
            }
        }
        guard !pendingIDs.isEmpty else { return }

        cancelledItemIDs.removeAll()
        isRunning = true
        let optsSnapshot = options
        let pandocBin = pandocPath
        let typstBin = typstPath
        let textutilBin = textutilPath
        let hasMarkItDown = isMarkItDownAvailable
        let hasDocling = isDoclingAvailable
        let blueprint = PipelineBlueprintFactory.documentConvert(
            settings: context?.settings ?? AppSettings(),
            options: optsSnapshot,
            isLite: isLite,
            pandocReady: pandocBin != nil,
            typstReady: typstBin != nil,
            lang: lang
        )
        telemetry?.beginRun(.documentConvert, blueprint: blueprint, inputCount: pendingIDs.count)

        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var successCount = 0
            var lastErrorMsg: String?
            for id in pendingIDs {
                if Task.isCancelled || self.cancelledItemIDs.contains(id) {
                    self.markItemStatus(id, .cancelled)
                    continue
                }
                guard let idx = self.items.firstIndex(where: { $0.id == id }) else { continue }
                let inputURL = self.items[idx].inputURL
                let outputURL = Self.resolveOutputURL(for: inputURL, options: optsSnapshot)
                let start = Date()

                do {
                    let planResult = Self.resolvePlan(
                        inputExtension: inputURL.pathExtension,
                        options: optsSnapshot,
                        hasPandoc: pandocBin != nil,
                        hasTypst: typstBin != nil,
                        isLite: isLite,
                        hasMarkItDown: hasMarkItDown,
                        hasDocling: hasDocling
                    )
                    let plan = try planResult.get()
                    self.markItemStatus(id, .converting(stage: plan.route.badgeLabel(lang)))
                    self.telemetry?.enterStage(.documentConvert, stage: .docParse, blueprint: blueprint, progress: 0.25, detail: inputURL.lastPathComponent)

                    let effectiveRoute = try await self.executePlan(
                        itemID: id,
                        plan: plan,
                        inputURL: inputURL,
                        outputURL: outputURL,
                        options: optsSnapshot,
                        context: context,
                        lang: lang,
                        pandocPath: pandocBin,
                        typstPath: typstBin,
                        textutilPath: textutilBin
                    )

                    let elapsedMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    let size = Self.fileSize(at: outputURL)
                    self.markItemCompleted(id, outputURL: outputURL, outputSizeBytes: size, elapsedMs: elapsedMs, route: effectiveRoute)
                    successCount += 1
                    DiagnosticSessionStore.shared.record(
                        level: .info,
                        domain: .uiUpdatesAndLAN,
                        source: "DocumentConverterService",
                        message: "Converted \(inputURL.lastPathComponent) -> \(outputURL.lastPathComponent) via \(effectiveRoute.rawValue) (\(elapsedMs) ms, \(size) B)"
                    )
                } catch is CancellationError {
                    self.markItemStatus(id, .cancelled)
                } catch let err as DocumentConverterError {
                    if case .cancelled = err {
                        self.markItemStatus(id, .cancelled)
                    } else {
                        lastErrorMsg = err.localizedMessage(lang)
                        self.markItemStatus(id, .failed(err.localizedMessage(lang)))
                        DiagnosticSessionStore.shared.record(
                            level: .error,
                            domain: .uiUpdatesAndLAN,
                            source: "DocumentConverterService",
                            message: "Failed \(inputURL.lastPathComponent): \(err.localizedMessage(.en))"
                        )
                    }
                } catch {
                    lastErrorMsg = error.localizedDescription
                    self.markItemStatus(id, .failed(error.localizedDescription))
                    DiagnosticSessionStore.shared.record(
                        level: .error,
                        domain: .uiUpdatesAndLAN,
                        source: "DocumentConverterService",
                        message: "Failed \(inputURL.lastPathComponent): \(error.localizedDescription)"
                    )
                }
            }

            self.activeProcess = nil
            self.isRunning = false
            self.runTask = nil
            if successCount > 0 {
                self.telemetry?.finishRun(.documentConvert, blueprint: blueprint, outputCount: successCount)
                if playSound {
                    SoundFeedbackService.shared.play(.ocrComplete, enabled: true)
                }
            } else if let lastErrorMsg {
                self.telemetry?.failStage(.documentConvert, stage: .docExport, message: lastErrorMsg)
            } else {
                self.telemetry?.reset(.documentConvert)
            }
        }
    }

    private func executePlan(
        itemID: UUID,
        plan: DocumentConversionPlan,
        inputURL: URL,
        outputURL: URL,
        options: DocumentConversionOptions,
        context: DocumentConversionRuntimeContext?,
        lang: AppLanguage,
        pandocPath: String?,
        typstPath: String?,
        textutilPath: String?
    ) async throws -> DocumentRouteKind {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("picktype_doc_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        switch plan.route {
        case .pdfKitText, .picktypeVLM, .markitdown, .docling, .aiPipeline:
            return try await executeStagedLayer3Pipeline(
                itemID: itemID,
                initialRoute: plan.route,
                inputURL: inputURL,
                outputURL: outputURL,
                options: options,
                context: context,
                lang: lang,
                tempDir: tempDir,
                pandocPath: pandocPath,
                typstPath: typstPath,
                textutilPath: textutilPath
            )
        default:
            try await executeDirectLayer12(
                route: plan.route,
                inputURL: inputURL,
                outputURL: outputURL,
                options: options,
                tempDir: tempDir,
                pandocPath: pandocPath,
                typstPath: typstPath,
                textutilPath: textutilPath
            )
            return plan.route
        }
    }

    private func executeStagedLayer3Pipeline(
        itemID: UUID,
        initialRoute: DocumentRouteKind,
        inputURL: URL,
        outputURL: URL,
        options: DocumentConversionOptions,
        context: DocumentConversionRuntimeContext?,
        lang: AppLanguage,
        tempDir: URL,
        pandocPath: String?,
        typstPath: String?,
        textutilPath: String?
    ) async throws -> DocumentRouteKind {
        let ext = inputURL.pathExtension.lowercased()
        let isLite = context?.isLite ?? true
        var effectiveRoute = initialRoute

        // Stage 1: Extract Markdown
        var markdown = ""
        switch initialRoute {
        case .markitdown, .docling:
            guard let ocrBasePath = context?.settings.ocrBasePath, !isLite else {
                throw DocumentConverterError.toolMissing(initialRoute.rawValue)
            }
            let expanded = (ocrBasePath as NSString).expandingTildeInPath
            let pyPath = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent(".venv/bin/python").path
            let scriptPath = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent("doc_parser.py").path
            let outMD = tempDir.appendingPathComponent("extracted.md")
            markItemStatus(itemID, .converting(stage: L10n.t("解析文档 (\(initialRoute.badgeLabel(lang)))…", "Parsing (\(initialRoute.badgeLabel(lang)))…", lang)))
            try await runProcess(
                executable: pyPath,
                arguments: [scriptPath, "--framework", initialRoute.rawValue, "--file", inputURL.path, "--out", outMD.path],
                toolName: initialRoute.rawValue
            )
            markdown = (try? String(contentsOf: outMD, encoding: .utf8)) ?? ""

        case .picktypeVLM:
            markdown = try await extractWithPicktypeVLM(
                itemID: itemID,
                inputURL: inputURL,
                options: options,
                context: context,
                lang: lang
            )

        case .pdfKitText:
            markItemStatus(itemID, .converting(stage: L10n.t("提取 PDF 文本…", "Extracting PDF text…", lang)))
            let extracted = DocumentMarkdownPipeline.extractPDFTextWithPDFKit(at: inputURL)
            if DocumentMarkdownPipeline.shouldUseVisualOCRForPDF(
                avgCharsPerPage: extracted.avgCharsPerPage,
                framework: options.parseFramework,
                isLite: isLite
            ), context?.mlxManager != nil {
                effectiveRoute = .picktypeVLM
                markdown = try await extractWithPicktypeVLM(
                    itemID: itemID,
                    inputURL: inputURL,
                    options: options,
                    context: context,
                    lang: lang
                )
            } else {
                markdown = extracted.markdown
            }

        default:
            markdown = try await extractToMarkdownForPipeline(
                inputURL: inputURL,
                ext: ext,
                tempDir: tempDir,
                pandocPath: pandocPath,
                textutilPath: textutilPath
            )
        }

        if Task.isCancelled || cancelledItemIDs.contains(itemID) {
            throw DocumentConverterError.cancelled
        }

        guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DocumentConverterError.pdfRenderFailed(L10n.t(
                "未提取到可用文本，完整版可切换为「内置视觉版面」识别扫描件",
                "No selectable text found. Switch to Built-in Layout Vision for scanned PDFs.",
                lang
            ))
        }

        // Stage 2: Optional AI Layout Polishing
        if options.aiPolishLayout, let context {
            let docBP = PipelineBlueprintFactory.documentConvert(
                settings: context.settings,
                options: options,
                isLite: isLite,
                pandocReady: pandocPath != nil,
                typstReady: typstPath != nil,
                lang: lang
            )
            telemetry?.enterStage(.documentConvert, stage: .docPolish, blueprint: docBP, progress: 0.45, detail: L10n.t("排版精修中", "Polishing", lang))
            markdown = try await polishMarkdownWithAI(
                itemID: itemID,
                markdown: markdown,
                context: context,
                lang: lang
            )
            if options.aiPolishLayout && effectiveRoute == .aiPipeline {
                effectiveRoute = .aiPipeline
            }
        }

        if Task.isCancelled || cancelledItemIDs.contains(itemID) {
            throw DocumentConverterError.cancelled
        }

        // Stage 3: Optional Convert + Translate (single / bilingual)
        if options.translateMode != .off, let context {
            let docBP = PipelineBlueprintFactory.documentConvert(
                settings: context.settings,
                options: options,
                isLite: isLite,
                pandocReady: pandocPath != nil,
                typstReady: typstPath != nil,
                lang: lang
            )
            telemetry?.enterStage(.documentConvert, stage: .docTranslate, blueprint: docBP, progress: 0.72, detail: L10n.t("翻译文档中", "Translating", lang))
            markdown = try await translateMarkdownBlocks(
                itemID: itemID,
                markdown: markdown,
                options: options,
                context: context,
                lang: lang
            )
        }

        if Task.isCancelled || cancelledItemIDs.contains(itemID) {
            throw DocumentConverterError.cancelled
        }

        // Stage 4: Export processed Markdown to target Layer 1/2 format
        let docExportBP = PipelineBlueprintFactory.documentConvert(
            settings: context?.settings ?? AppSettings(),
            options: options,
            isLite: isLite,
            pandocReady: pandocPath != nil,
            typstReady: typstPath != nil,
            lang: lang
        )
        telemetry?.enterStage(.documentConvert, stage: .docExport, blueprint: docExportBP, progress: 0.90, detail: options.outputFormat.shortBadge)
        let processedMD = tempDir.appendingPathComponent("processed.md")
        try markdown.write(to: processedMD, atomically: true, encoding: .utf8)

        if options.outputFormat == .md {
            try FileManager.default.copyItem(at: processedMD, to: outputURL)
            return effectiveRoute
        }

        let exportPlan = try Self.resolvePlan(
            inputExtension: "md",
            options: {
                var exportOpts = options
                exportOpts.aiPolishLayout = false
                exportOpts.translateMode = .off
                exportOpts.parseFramework = .nativeFast
                return exportOpts
            }(),
            hasPandoc: pandocPath != nil,
            hasTypst: typstPath != nil,
            isLite: isLite
        ).get()

        try await executeDirectLayer12(
            route: exportPlan.route,
            inputURL: processedMD,
            outputURL: outputURL,
            options: options,
            tempDir: tempDir,
            pandocPath: pandocPath,
            typstPath: typstPath,
            textutilPath: textutilPath
        )
        return effectiveRoute
    }

    private func extractWithPicktypeVLM(
        itemID: UUID,
        inputURL: URL,
        options: DocumentConversionOptions,
        context: DocumentConversionRuntimeContext?,
        lang: AppLanguage
    ) async throws -> String {
        guard let context, let mlxManager = context.mlxManager, !context.isLite else {
            throw DocumentConverterError.toolMissing("Picktype Layout Vision")
        }
        markItemStatus(itemID, .converting(stage: L10n.t("视觉版面解析中…", "Layout vision parsing…", lang)))
        let baseURL = try await mlxManager.ensureRunning()
        let vlmModel = context.settings.selectedVLMModel
        let layoutModel = context.settings.selectedLayoutModel
        let hints = context.lexiconStore?.vlmPromptHints(modelID: vlmModel) ?? []
        let result = try await MLXOCRClient().recognize(
            fileURL: inputURL,
            serverBaseURL: baseURL,
            vlmModel: vlmModel,
            layoutModel: layoutModel,
            termHints: hints,
            skipHeadersFooters: options.skipHeadersFooters
        )
        return result.markdown
    }

    private func extractToMarkdownForPipeline(
        inputURL: URL,
        ext: String,
        tempDir: URL,
        pandocPath: String?,
        textutilPath: String?
    ) async throws -> String {
        if ext == "md" || ext == "markdown" || ext == "txt" {
            return try String(contentsOf: inputURL, encoding: .utf8)
        }
        let interimMD = tempDir.appendingPathComponent("interim.md")
        var mdOpts = DocumentConversionOptions()
        mdOpts.outputFormat = .md
        mdOpts.useGFM = true
        mdOpts.extractMedia = false

        if (ext == "doc" || ext == "rtfd"), let textutilPath, let pandocPath {
            let interimHTML = tempDir.appendingPathComponent("interim.html")
            try await runProcess(
                executable: textutilPath,
                arguments: ["-convert", "html", "-output", interimHTML.path, inputURL.path],
                toolName: "textutil"
            )
            let args = Self.buildPandocArguments(inputURL: interimHTML, outputURL: interimMD, inputFormatOverride: "html", options: mdOpts)
            try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")
            return try String(contentsOf: interimMD, encoding: .utf8)
        }
        if let pandocPath {
            let args = Self.buildPandocArguments(inputURL: inputURL, outputURL: interimMD, options: mdOpts)
            try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")
            return try String(contentsOf: interimMD, encoding: .utf8)
        }
        if Self.textutilSupportedInputExtensions.contains(ext), let textutilPath {
            let interimTXT = tempDir.appendingPathComponent("interim.txt")
            try await runProcess(
                executable: textutilPath,
                arguments: ["-convert", "txt", "-output", interimTXT.path, inputURL.path],
                toolName: "textutil"
            )
            return try String(contentsOf: interimTXT, encoding: .utf8)
        }
        throw DocumentConverterError.pandocRequired(sourceExt: ext, targetFormat: .md)
    }

    private func polishMarkdownWithAI(
        itemID: UUID,
        markdown: String,
        context: DocumentConversionRuntimeContext,
        lang: AppLanguage
    ) async throws -> String {
        let chunks = DocumentMarkdownPipeline.chunkMarkdownForPolish(markdown, maxChars: 3400)
        guard !chunks.isEmpty else { return markdown }
        let sysPrompt = DocumentMarkdownPipeline.polishSystemPrompt(lang)
        let apiKey = (KeychainStore.loadAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let useBYOK = context.isLite || context.settings.translationEngine == .customAPI || (!apiKey.isEmpty && context.mlxManager == nil)

        var polished: [String] = []
        polished.reserveCapacity(chunks.count)
        for (idx, chunk) in chunks.enumerated() {
            if Task.isCancelled || cancelledItemIDs.contains(itemID) {
                throw DocumentConverterError.cancelled
            }
            markItemStatus(itemID, .converting(stage: L10n.t("排版精修 \(idx + 1)/\(chunks.count)…", "Polishing \(idx + 1)/\(chunks.count)…", lang)))
            if useBYOK {
                guard !apiKey.isEmpty else {
                    throw DocumentConverterError.pdfRenderFailed(L10n.t(
                        "请先在设置中填写自定义接口密钥以启用排版精修",
                        "Configure an API key in Translation Settings to enable AI layout polish",
                        lang
                    ))
                }
                let cleaned = try await DocumentMarkdownPipeline.callBYOKChatCompletion(
                    baseURL: context.settings.customAPIBaseURL,
                    model: context.settings.customAPIModel,
                    apiKey: apiKey,
                    systemPrompt: sysPrompt,
                    userContent: chunk
                )
                polished.append(cleaned.isEmpty ? chunk : cleaned)
            } else if let mlxManager = context.mlxManager {
                let opts = TranslationRequestOptions(
                    persona: .custom,
                    customPersonaPrompt: sysPrompt,
                    glossary: nil,
                    mlxModel: ModelResolver.modelArgument(.translateLocal, settings: context.settings),
                    apiBaseURL: context.settings.customAPIBaseURL,
                    apiKey: apiKey,
                    apiModel: context.settings.customAPIModel,
                    usePersistentCache: false
                )
                let res = try await context.translationService.translate(
                    text: chunk,
                    targetLang: lang == .en ? .en : .zhHans,
                    engine: .localMLX,
                    mlxManager: mlxManager,
                    options: opts
                )
                let cleaned = res.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
                polished.append(cleaned.isEmpty ? chunk : cleaned)
            } else {
                polished.append(chunk)
            }
        }
        return polished.joined(separator: "\n\n")
    }

    private func translateMarkdownBlocks(
        itemID: UUID,
        markdown: String,
        options: DocumentConversionOptions,
        context: DocumentConversionRuntimeContext,
        lang: AppLanguage
    ) async throws -> String {
        let blocks = DocumentMarkdownPipeline.splitTranslatableBlocks(markdown)
        let targetIndices = blocks.enumerated().compactMap { $0.element.isTranslatable ? $0.offset : nil }
        guard !targetIndices.isEmpty else { return markdown }

        let targetLang = options.useCustomTargetLanguage ? options.targetLanguage : context.settings.translationTargetLang
        let engine: TranslationEngine = context.isLite && context.settings.translationEngine == .localMLX
            ? .google
            : context.settings.translationEngine
        let apiKey = (KeychainStore.loadAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let glossaryPayload = context.isLite ? nil : context.lexiconStore?.translationGlossaryPayload()

        let reqOptions = TranslationRequestOptions(
            persona: context.settings.translationPersona,
            customPersonaPrompt: context.settings.customPersonaPrompt,
            glossary: (glossaryPayload?.isEmpty == false) ? glossaryPayload : nil,
            mlxModel: context.isLite ? nil : ModelResolver.modelArgument(.translateLocal, settings: context.settings),
            apiBaseURL: context.settings.customAPIBaseURL,
            apiKey: apiKey,
            apiModel: context.settings.customAPIModel,
            usePersistentCache: context.settings.translationMemoryEnabled
        )

        var translations: [Int: String] = [:]
        for (step, blockIndex) in targetIndices.enumerated() {
            if Task.isCancelled || cancelledItemIDs.contains(itemID) {
                throw DocumentConverterError.cancelled
            }
            markItemStatus(
                itemID,
                .converting(stage: L10n.t("正在翻译 \(step + 1)/\(targetIndices.count)…", "Translating \(step + 1)/\(targetIndices.count)…", lang))
            )
            let sourceText = blocks[blockIndex].text
            let res = try await context.translationService.translate(
                text: sourceText,
                targetLang: targetLang,
                engine: engine,
                mlxManager: context.isLite ? nil : context.mlxManager,
                options: reqOptions
            )
            translations[blockIndex] = res.translatedText
        }

        return DocumentMarkdownPipeline.assembleTranslated(
            blocks: blocks,
            translations: translations,
            mode: options.translateMode
        )
    }

    private func executeDirectLayer12(
        route: DocumentRouteKind,
        inputURL: URL,
        outputURL: URL,
        options: DocumentConversionOptions,
        tempDir: URL,
        pandocPath: String?,
        typstPath: String?,
        textutilPath: String?
    ) async throws {
        let ext = inputURL.pathExtension.lowercased()
        let stem = inputURL.deletingPathExtension().lastPathComponent
        let cssURL = tempDir.appendingPathComponent("style.css")
        let css = Self.buildCSS(options: options)
        try css.write(to: cssURL, atomically: true, encoding: .utf8)

        let mediaExtractDir: URL? = {
            guard options.extractMedia, (options.outputFormat == .md || options.outputFormat == .html) else {
                return nil
            }
            return outputURL.deletingLastPathComponent().appendingPathComponent("\(stem)_media", isDirectory: true)
        }()

        switch route {
        case .pandoc:
            guard let pandocPath else { throw DocumentConverterError.toolMissing("pandoc") }
            let args = Self.buildPandocArguments(
                inputURL: inputURL,
                outputURL: outputURL,
                options: options,
                cssURL: (options.outputFormat == .html || options.outputFormat == .epub) ? cssURL : nil,
                mediaExtractDir: mediaExtractDir
            )
            try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")

        case .textutil:
            guard let textutilPath else { throw DocumentConverterError.toolMissing("textutil") }
            let args = ["-convert", options.outputFormat.fileExtension, "-output", outputURL.path, inputURL.path]
            try await runProcess(executable: textutilPath, arguments: args, toolName: "textutil")

        case .textutilThenPandoc:
            guard let textutilPath else { throw DocumentConverterError.toolMissing("textutil") }
            guard let pandocPath else { throw DocumentConverterError.toolMissing("pandoc") }
            let interimHTML = tempDir.appendingPathComponent("interim.html")
            try await runProcess(
                executable: textutilPath,
                arguments: ["-convert", "html", "-output", interimHTML.path, inputURL.path],
                toolName: "textutil"
            )
            let args = Self.buildPandocArguments(
                inputURL: interimHTML,
                outputURL: outputURL,
                inputFormatOverride: "html",
                options: options,
                cssURL: (options.outputFormat == .html || options.outputFormat == .epub) ? cssURL : nil,
                mediaExtractDir: mediaExtractDir,
                typstPath: options.outputFormat == .pdf ? typstPath : nil
            )
            try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")

        case .nativeMarkdown:
            let mdText = try String(contentsOf: inputURL, encoding: .utf8)
            if options.outputFormat == .txt {
                try mdText.write(to: outputURL, atomically: true, encoding: .utf8)
            } else {
                let fragment = Self.fallbackMarkdownToHTML(mdText, title: stem)
                let htmlDoc = Self.wrapHTMLDocument(bodyHTML: fragment, title: stem, css: css)
                try htmlDoc.write(to: outputURL, atomically: true, encoding: .utf8)
            }

        case .nativeMarkdownThenTextutil:
            guard let textutilPath else { throw DocumentConverterError.toolMissing("textutil") }
            let mdText = try String(contentsOf: inputURL, encoding: .utf8)
            let fragment = Self.fallbackMarkdownToHTML(mdText, title: stem)
            let htmlDoc = Self.wrapHTMLDocument(bodyHTML: fragment, title: stem, css: css)
            let tempHTML = tempDir.appendingPathComponent("rendered.html")
            try htmlDoc.write(to: tempHTML, atomically: true, encoding: .utf8)
            let args = ["-convert", options.outputFormat.fileExtension, "-output", outputURL.path, tempHTML.path]
            try await runProcess(executable: textutilPath, arguments: args, toolName: "textutil")

        case .typstPDF:
            guard let pandocPath else { throw DocumentConverterError.toolMissing("pandoc") }
            guard let typstPath else { throw DocumentConverterError.toolMissing("typst") }
            let args = Self.buildPandocArguments(
                inputURL: inputURL,
                outputURL: outputURL,
                options: options,
                typstPath: typstPath
            )
            try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")

        case .webKitPDF:
            let tempHTML = tempDir.appendingPathComponent("print.html")
            let tempMediaDir = tempDir.appendingPathComponent("media", isDirectory: true)
            if ext == "html" || ext == "htm" {
                let rawHTML = try String(contentsOf: inputURL, encoding: .utf8)
                let styled: String
                if rawHTML.lowercased().contains("<html") {
                    styled = rawHTML.replacingOccurrences(
                        of: "</head>",
                        with: "<style>\n\(css)\n</style>\n</head>",
                        options: .caseInsensitive
                    )
                } else {
                    styled = Self.wrapHTMLDocument(bodyHTML: rawHTML, title: stem, css: css)
                }
                try styled.write(to: tempHTML, atomically: true, encoding: .utf8)
                try await Self.renderHTMLFileToPDF(
                    htmlFileURL: tempHTML,
                    readAccessURL: inputURL.deletingLastPathComponent(),
                    outputURL: outputURL,
                    options: options
                )
            } else if let pandocPath, ext != "doc", ext != "rtfd" {
                var htmlOpts = options
                htmlOpts.outputFormat = .html
                htmlOpts.extractMedia = true
                let args = Self.buildPandocArguments(
                    inputURL: inputURL,
                    outputURL: tempHTML,
                    options: htmlOpts,
                    cssURL: cssURL,
                    mediaExtractDir: tempMediaDir
                )
                try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")
                try await Self.renderHTMLFileToPDF(
                    htmlFileURL: tempHTML,
                    readAccessURL: tempDir,
                    outputURL: outputURL,
                    options: options
                )
            } else if ext == "md" || ext == "markdown" || ext == "txt" {
                let raw = try String(contentsOf: inputURL, encoding: .utf8)
                let fragment: String
                if ext == "txt" {
                    fragment = "<pre style=\"white-space: pre-wrap; border: none; background: transparent; padding: 0;\">\(Self.escapeHTML(raw))</pre>"
                } else {
                    fragment = Self.fallbackMarkdownToHTML(raw, title: stem)
                }
                let doc = Self.wrapHTMLDocument(bodyHTML: fragment, title: stem, css: css)
                try doc.write(to: tempHTML, atomically: true, encoding: .utf8)
                try await Self.renderHTMLFileToPDF(
                    htmlFileURL: tempHTML,
                    readAccessURL: tempDir,
                    outputURL: outputURL,
                    options: options
                )
            } else if let textutilPath {
                let interimHTML = tempDir.appendingPathComponent("interim.html")
                try await runProcess(
                    executable: textutilPath,
                    arguments: ["-convert", "html", "-output", interimHTML.path, inputURL.path],
                    toolName: "textutil"
                )
                let rawHTML = (try? String(contentsOf: interimHTML, encoding: .utf8)) ?? ""
                let injected = rawHTML.replacingOccurrences(
                    of: "</head>",
                    with: "<style>\n\(css)\n</style>\n</head>",
                    options: .caseInsensitive
                )
                try injected.write(to: tempHTML, atomically: true, encoding: .utf8)
                try await Self.renderHTMLFileToPDF(
                    htmlFileURL: tempHTML,
                    readAccessURL: tempDir,
                    outputURL: outputURL,
                    options: options
                )
            } else {
                throw DocumentConverterError.toolMissing("pandoc / textutil")
            }

        case .pdfKitText, .picktypeVLM, .markitdown, .docling, .aiPipeline:
            throw DocumentConverterError.unsupportedInput(ext)
        }
    }

    private func runProcess(executable: String, arguments: [String], toolName: String) async throws {
        try Task.checkCancellation()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        let extraPaths = "/opt/homebrew/bin:/usr/local/bin"
        env["PATH"] = "\(extraPaths):\(env["PATH"] ?? "/usr/bin:/bin")"
        proc.environment = env

        let stderrPipe = Pipe()
        proc.standardError = stderrPipe
        proc.standardOutput = Pipe()
        self.activeProcess = proc

        defer {
            if self.activeProcess === proc {
                self.activeProcess = nil
            }
        }

        let exitResult: (Int32, String) = try await withCheckedThrowingContinuation { cont in
            proc.terminationHandler = { finished in
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let errStr = String(data: errData, encoding: .utf8) ?? ""
                cont.resume(returning: (finished.terminationStatus, errStr))
            }
            do {
                try proc.run()
            } catch {
                cont.resume(throwing: error)
            }
        }

        if Task.isCancelled {
            throw DocumentConverterError.cancelled
        }
        if exitResult.0 != 0 {
            throw DocumentConverterError.processFailed(
                tool: toolName,
                code: exitResult.0,
                detail: String(exitResult.1.prefix(400))
            )
        }
    }

    private func markItemStatus(_ id: UUID, _ status: DocumentConversionItemStatus) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].status = status
    }

    private func markItemCompleted(
        _ id: UUID,
        outputURL: URL,
        outputSizeBytes: Int64,
        elapsedMs: Int,
        route: DocumentRouteKind
    ) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].outputURL = outputURL
        items[idx].status = .completed(
            outputURL: outputURL,
            outputSizeBytes: outputSizeBytes,
            elapsedMs: elapsedMs,
            route: route
        )
    }

    public nonisolated static func fileSize(at url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if isDir.boolValue {
            guard let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { return 0 }
            var total: Int64 = 0
            for case let child as URL in enumerator {
                if let vals = try? child.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                   vals.isRegularFile == true,
                   let sz = vals.fileSize {
                    total += Int64(sz)
                }
            }
            return total
        }
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int64 {
            return size
        }
        return 0
    }

    private nonisolated static func probeFile(at url: URL) -> DocumentProbeInfo {
        let ext = url.pathExtension.lowercased()
        let isBundle = (ext == "rtfd")
        let size = fileSize(at: url)
        var wordCount: Int? = nil
        if !isBundle && size > 0 && size < 4_000_000,
           ["md", "markdown", "txt", "html", "htm", "tex"].contains(ext),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            let tokens = text.split { $0.isWhitespace || $0.isNewline }.count
            wordCount = max(0, tokens)
        }
        return DocumentProbeInfo(
            fileSizeBytes: size,
            sourceExtension: ext,
            estimatedWordCount: wordCount,
            isPackageBundle: isBundle
        )
    }
}
