import Foundation
import PDFKit
import Testing
@testable import LocalOCRCore

@Suite("Phase 2 · Document Format Converter (Layers 1 & 2)")
struct DocumentConverterTests {
    @Test("collectSupportedInputs deduplicates and treats .rtfd packages as atomic documents")
    func collectInputsHandlesRTFD() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("picktype_doc_collect_\(UUID().uuidString)", isDirectory: true)
        let rtfd = root.appendingPathComponent("note.rtfd", isDirectory: true)
        try fm.createDirectory(at: rtfd, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let md = root.appendingPathComponent("readme.md")
        let txtInsideRTFD = rtfd.appendingPathComponent("TXT.rtf")
        let nestedImage = rtfd.appendingPathComponent("image.png")
        let ignored = root.appendingPathComponent("video.mp4")

        try Data("# Hello".utf8).write(to: md)
        try Data("{\\rtf1 hi}".utf8).write(to: txtInsideRTFD)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: nestedImage)
        try Data([0x00]).write(to: ignored)

        let collected = DocumentConverterService.collectSupportedInputs(from: [root, md, rtfd])
        let names = Set(collected.map(\.lastPathComponent))
        #expect(names == ["readme.md", "note.rtfd"])
        #expect(!names.contains("TXT.rtf"))
        #expect(!names.contains("video.mp4"))
    }

    @Test("resolvePlan selects deterministic routes across Pandoc, textutil, native Markdown, WebKit PDF, and Typst")
    func resolvePlanMatrix() throws {
        // .md -> .docx with/without Pandoc
        var opt = DocumentConversionOptions()
        opt.outputFormat = .docx
        #expect(try DocumentConverterService.resolvePlan(inputExtension: "md", options: opt, hasPandoc: true, hasTypst: false).get().route == .pandoc)
        #expect(try DocumentConverterService.resolvePlan(inputExtension: "md", options: opt, hasPandoc: false, hasTypst: false).get().route == .nativeMarkdownThenTextutil)

        // .doc -> .docx uses textutil directly
        #expect(try DocumentConverterService.resolvePlan(inputExtension: "doc", options: opt, hasPandoc: true, hasTypst: false).get().route == .textutil)
        #expect(try DocumentConverterService.resolvePlan(inputExtension: "doc", options: opt, hasPandoc: false, hasTypst: false).get().route == .textutil)

        // .doc -> .md needs Pandoc after textutil
        opt.outputFormat = .md
        #expect(try DocumentConverterService.resolvePlan(inputExtension: "doc", options: opt, hasPandoc: true, hasTypst: false).get().route == .textutilThenPandoc)
        if case .failure(.pandocRequired) = DocumentConverterService.resolvePlan(inputExtension: "doc", options: opt, hasPandoc: false, hasTypst: false) {
            // expected
        } else {
            Issue.record("Expected pandocRequired for .doc -> .md without Pandoc")
        }

        // .epub -> .md requires Pandoc
        if case .failure(.pandocRequired) = DocumentConverterService.resolvePlan(inputExtension: "epub", options: opt, hasPandoc: false, hasTypst: false) {
            // expected
        } else {
            Issue.record("Expected pandocRequired for .epub -> .md without Pandoc")
        }

        // .md -> .pdf defaults to WebKit PDF; Typst only when selected & available
        opt.outputFormat = .pdf
        opt.pdfEngine = .nativeWebKit
        #expect(try DocumentConverterService.resolvePlan(inputExtension: "md", options: opt, hasPandoc: false, hasTypst: false).get().route == .webKitPDF)

        opt.pdfEngine = .typst
        #expect(try DocumentConverterService.resolvePlan(inputExtension: "md", options: opt, hasPandoc: true, hasTypst: true).get().route == .typstPDF)
        #expect(try DocumentConverterService.resolvePlan(inputExtension: "md", options: opt, hasPandoc: true, hasTypst: false).get().route == .webKitPDF)
    }

    @Test("buildPandocArguments covers GFM, TOC, media extraction, EPUB3 metadata, cover, CSS, and Typst")
    func buildPandocArgs() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_doc_args_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let input = dir.appendingPathComponent("book.docx")
        let cover = dir.appendingPathComponent("cover.png")
        let css = dir.appendingPathComponent("style.css")
        try Data([0x89, 0x50]).write(to: cover)
        try Data("body{}".utf8).write(to: css)

        // Markdown GFM + TOC + extract media
        var mdOpt = DocumentConversionOptions()
        mdOpt.outputFormat = .md
        mdOpt.useGFM = true
        mdOpt.extractMedia = true
        mdOpt.includeTOC = true
        mdOpt.tocDepth = 2
        let mdArgs = DocumentConverterService.buildPandocArguments(
            inputURL: input,
            outputURL: dir.appendingPathComponent("out.md"),
            options: mdOpt,
            mediaExtractDir: dir.appendingPathComponent("book_media")
        )
        #expect(mdArgs.contains("gfm"))
        #expect(mdArgs.contains("--wrap=none"))
        #expect(mdArgs.contains("--extract-media"))
        #expect(mdArgs.contains("--toc"))
        #expect(mdArgs.contains("--toc-depth=2"))

        // EPUB3 with metadata, cover, CSS
        var epubOpt = DocumentConversionOptions()
        epubOpt.outputFormat = .epub
        epubOpt.epubTitle = "Test Book"
        epubOpt.epubAuthor = "Picktype"
        epubOpt.epubCoverPath = cover.path
        let epubArgs = DocumentConverterService.buildPandocArguments(
            inputURL: input,
            outputURL: dir.appendingPathComponent("out.epub"),
            options: epubOpt,
            cssURL: css
        )
        #expect(epubArgs.contains("epub3"))
        #expect(epubArgs.contains("title=Test Book"))
        #expect(epubArgs.contains("author=Picktype"))
        #expect(epubArgs.contains("--epub-cover-image"))
        #expect(epubArgs.contains("--css"))

        // Typst PDF
        var pdfOpt = DocumentConversionOptions()
        pdfOpt.outputFormat = .pdf
        pdfOpt.pdfEngine = .typst
        pdfOpt.paperSize = .letter
        pdfOpt.fontSizePt = 12
        pdfOpt.marginMillimeters = 18
        let pdfArgs = DocumentConverterService.buildPandocArguments(
            inputURL: input,
            outputURL: dir.appendingPathComponent("out.pdf"),
            options: pdfOpt,
            typstPath: "/opt/homebrew/bin/typst"
        )
        #expect(pdfArgs.contains("--pdf-engine"))
        #expect(pdfArgs.contains("/opt/homebrew/bin/typst"))
        #expect(pdfArgs.contains("papersize=us-letter"))
        #expect(pdfArgs.contains("fontsize=12pt"))
        #expect(pdfArgs.contains("margin-x=18mm"))
    }

    @Test("fallbackMarkdownToHTML and buildCSS generate clean CJK-ready markup and all 3 style presets")
    func markdownAndCSSGeneration() {
        let md = """
        # 标题 Title

        这里有 **粗体** 和 *斜体* 以及 `code` 与 [链接](https://example.com) 及 <script>.

        - 条目一
        - 条目二

        ```swift
        let x = 1 < 2
        ```
        """
        let html = DocumentConverterService.fallbackMarkdownToHTML(md, title: "Demo")
        #expect(html.contains("<h1>标题 Title</h1>"))
        #expect(html.contains("<strong>粗体</strong>"))
        #expect(html.contains("<em>斜体</em>"))
        #expect(html.contains("<code>code</code>"))
        #expect(html.contains("<a href=\"https://example.com\">链接</a>"))
        #expect(html.contains("&lt;script&gt;"))
        #expect(html.contains("<ul>"))
        #expect(html.contains("<pre><code>let x = 1 &lt; 2</code></pre>"))

        for preset in DocumentStylePreset.allCases {
            var opt = DocumentConversionOptions()
            opt.stylePreset = preset
            opt.paperSize = .a4
            let css = DocumentConverterService.buildCSS(options: opt)
            #expect(css.contains("@page"))
            #expect(css.contains("size: A4;"))
        }
    }

    @Test("End-to-end smoke test: textutil, pandoc (when installed), and native WebKit PDF rendering")
    @MainActor
    func realConversionSmokeTests() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_doc_e2e_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let mdURL = dir.appendingPathComponent("sample.md")
        let longParagraphs = (1...28).map { i in
            "第 \(i) 段：这是一段用于验证 Picktype 文档转换管线多页矢量 PDF 分页排版能力的中文与 English 混合正文，确保页面尺寸、边距与断行自然且没有卡死或裁切。"
        }.joined(separator: "\n\n")
        let mdContent = "# Picktype 文档测试\n\n\(longParagraphs)\n\n- 第一项\n- 第二项\n"
        try mdContent.write(to: mdURL, atomically: true, encoding: .utf8)

        // 1. textutil HTML -> RTF -> DOCX
        let htmlURL = dir.appendingPathComponent("sample.html")
        let opt = DocumentConversionOptions()
        let fullHTML = DocumentConverterService.wrapHTMLDocument(
            bodyHTML: DocumentConverterService.fallbackMarkdownToHTML(mdContent, title: "Sample"),
            title: "Sample",
            css: DocumentConverterService.buildCSS(options: opt)
        )
        try fullHTML.write(to: htmlURL, atomically: true, encoding: .utf8)

        let rtfURL = dir.appendingPathComponent("out.rtf")
        try runSync(DocumentConverterService.textutilExecutablePath, ["-convert", "rtf", "-output", rtfURL.path, htmlURL.path])
        #expect((try fm.attributesOfItem(atPath: rtfURL.path)[.size] as? Int ?? 0) > 50)

        let tuDocxURL = dir.appendingPathComponent("tu_out.docx")
        try runSync(DocumentConverterService.textutilExecutablePath, ["-convert", "docx", "-output", tuDocxURL.path, rtfURL.path])
        #expect((try fm.attributesOfItem(atPath: tuDocxURL.path)[.size] as? Int ?? 0) > 500)

        // 2. Pandoc MD -> DOCX -> MD and MD -> EPUB (when available on host)
        if let pandoc = LocalModelScanner.findExecutable("pandoc") {
            let docxURL = dir.appendingPathComponent("pandoc_out.docx")
            try runSync(pandoc, DocumentConverterService.buildPandocArguments(
                inputURL: mdURL,
                outputURL: docxURL,
                options: {
                    var o = DocumentConversionOptions()
                    o.outputFormat = .docx
                    return o
                }()
            ))
            #expect((try fm.attributesOfItem(atPath: docxURL.path)[.size] as? Int ?? 0) > 500)

            let roundtripMD = dir.appendingPathComponent("roundtrip.md")
            try runSync(pandoc, DocumentConverterService.buildPandocArguments(
                inputURL: docxURL,
                outputURL: roundtripMD,
                options: {
                    var o = DocumentConversionOptions()
                    o.outputFormat = .md
                    o.useGFM = true
                    o.extractMedia = false
                    return o
                }()
            ))
            let roundtripText = try String(contentsOf: roundtripMD, encoding: .utf8)
            #expect(roundtripText.contains("Picktype"))

            let epubURL = dir.appendingPathComponent("pandoc_out.epub")
            try runSync(pandoc, DocumentConverterService.buildPandocArguments(
                inputURL: mdURL,
                outputURL: epubURL,
                options: {
                    var o = DocumentConversionOptions()
                    o.outputFormat = .epub
                    o.epubTitle = "Picktype Test"
                    o.includeTOC = true
                    return o
                }()
            ))
            #expect((try fm.attributesOfItem(atPath: epubURL.path)[.size] as? Int ?? 0) > 500)
        }

        // 3. Native WebKit HTML -> Multi-page vector PDF (A4)
        let pdfURL = dir.appendingPathComponent("native_out.pdf")
        try await DocumentConverterService.renderHTMLFileToPDF(
            htmlFileURL: htmlURL,
            readAccessURL: dir,
            outputURL: pdfURL,
            options: opt
        )
        let pdfData = try Data(contentsOf: pdfURL)
        #expect(pdfData.starts(with: Data("%PDF-".utf8)))
        let doc = try #require(PDFDocument(url: pdfURL))
        #expect(doc.pageCount >= 2)
        if let firstPage = doc.page(at: 0) {
            let box = firstPage.bounds(for: .mediaBox)
            #expect(abs(box.width - 595) < 2)
            #expect(abs(box.height - 842) < 2)
        }

        // 4. Round-trip PDFKit extraction from generated multi-page PDF
        let extracted = DocumentMarkdownPipeline.extractPDFTextWithPDFKit(at: pdfURL)
        #expect(extracted.pageCount >= 2)
        #expect(extracted.markdown.contains("Picktype"))
        #expect(extracted.avgCharsPerPage > DocumentMarkdownPipeline.scannedPDFThresholdCharsPerPage)
    }

    @Test("DocumentMarkdownPipeline preserves code blocks, chunks cleanly, and assembles translated/bilingual Markdown")
    func markdownPipelineLayer3() {
        let md = """
        # Hello World

        First paragraph line one.
        Line two.

        ```swift
        # not a heading
        let x = 1
        ```

        ---

        Second paragraph.
        """
        let blocks = DocumentMarkdownPipeline.splitTranslatableBlocks(md)
        let codeBlocks = blocks.filter { $0.kind == .fencedCode }
        #expect(codeBlocks.count == 1)
        #expect(codeBlocks[0].isTranslatable == false)
        #expect(blocks.contains { $0.kind == .horizontalRule })

        var translations: [Int: String] = [:]
        for (i, b) in blocks.enumerated() where b.isTranslatable {
            translations[i] = "译文\(i)\n第二行"
        }

        let single = DocumentMarkdownPipeline.assembleTranslated(blocks: blocks, translations: translations, mode: .translatedOnly)
        #expect(single.contains("# 译文0"))
        #expect(single.contains("# not a heading"))

        let bilingual = DocumentMarkdownPipeline.assembleTranslated(blocks: blocks, translations: translations, mode: .bilingual)
        #expect(bilingual.contains("# Hello World / 译文0"))
        #expect(bilingual.contains("> 第二行"))
        #expect(bilingual.contains("let x = 1"))

        let chunks = DocumentMarkdownPipeline.chunkMarkdownForPolish(md, maxChars: 200)
        #expect(!chunks.isEmpty)
        #expect(chunks.joined(separator: "\n").contains("let x = 1"))
    }

    @Test("shouldUseVisualOCRForPDF & backward-compatible DocumentConversionOptions decoding")
    func scannedPDFAndCodableCompat() throws {
        #expect(DocumentMarkdownPipeline.shouldUseVisualOCRForPDF(avgCharsPerPage: 10, framework: .auto, isLite: false) == true)
        #expect(DocumentMarkdownPipeline.shouldUseVisualOCRForPDF(avgCharsPerPage: 120, framework: .auto, isLite: false) == false)
        #expect(DocumentMarkdownPipeline.shouldUseVisualOCRForPDF(avgCharsPerPage: 5, framework: .auto, isLite: true) == false)
        #expect(DocumentMarkdownPipeline.shouldUseVisualOCRForPDF(avgCharsPerPage: 5, framework: .nativeFast, isLite: false) == false)
        #expect(DocumentMarkdownPipeline.shouldUseVisualOCRForPDF(avgCharsPerPage: 500, framework: .picktypeVLM, isLite: false) == true)

        // Phase 2 JSON payload missing Layer 3 fields must still decode cleanly
        let legacyJSON = #"{"outputFormat":"epub","pdfEngine":"nativeWebKit","stylePreset":"print","paperSize":"a4","fontSizePt":11,"marginMillimeters":20,"includeTOC":true,"tocDepth":3,"extractMedia":true,"useGFM":true,"epubTitle":"Old","epubAuthor":"","epubCoverPath":"","outputDirectory":""}"#
        let decoded = try JSONDecoder().decode(DocumentConversionOptions.self, from: Data(legacyJSON.utf8))
        #expect(decoded.outputFormat == .epub)
        #expect(decoded.epubTitle == "Old")
        #expect(decoded.parseFramework == .auto)
        #expect(decoded.aiPolishLayout == false)
        #expect(decoded.translateMode == .off)
    }

    @Test("computePageSlices snaps page breaks before straddling blocks without creating tiny trailing slices")
    func smartPaginationSlices() {
        let blocks: [(top: CGFloat, bottom: CGFloat)] = [
            (top: 0, bottom: 200),
            (top: 210, bottom: 520),
            (top: 540, bottom: 860),
            (top: 880, bottom: 1100),
        ]
        let slices = DocumentConverterService.computePageSlices(totalHeight: 1100, pageHeight: 600, blockBounds: blocks)
        #expect(slices.count == 2)
        #expect(slices[0].top == 0)
        #expect(slices[0].height == 540)
        #expect(slices[1].top == 540)
        #expect(slices[1].height == 560)

        // Single-page doc stays 1 slice
        let single = DocumentConverterService.computePageSlices(totalHeight: 420, pageHeight: 600, blockBounds: [])
        #expect(single.count == 1)
        #expect(single[0].height == 420)
    }

    private func runSync(_ executable: String, _ args: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw DocumentConverterError.processFailed(tool: executable, code: proc.terminationStatus, detail: errText)
        }
    }
}
