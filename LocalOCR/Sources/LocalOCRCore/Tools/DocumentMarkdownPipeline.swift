import Foundation
import PDFKit

// MARK: - Layer 3 Document Intelligence Models

public enum DocumentParseFramework: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto
    case nativeFast
    case picktypeVLM
    case markitdown
    case docling

    public var id: String { rawValue }

    public var isFullOnly: Bool {
        switch self {
        case .auto, .nativeFast: false
        case .picktypeVLM, .markitdown, .docling: true
        }
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .auto: L10n.t("自动选择", "Auto", lang)
        case .nativeFast: L10n.t("快速纯规则", "Fast Rule-Based", lang)
        case .picktypeVLM: L10n.t("内置视觉版面", "Built-in Layout Vision", lang)
        case .markitdown: "MarkItDown"
        case .docling: "Docling"
        }
    }
}

public enum DocumentTranslateMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case off
    case translatedOnly
    case bilingual

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .off: L10n.t("不翻译", "Off", lang)
        case .translatedOnly: L10n.t("转为译文", "Translated", lang)
        case .bilingual: L10n.t("双语对照", "Bilingual", lang)
        }
    }
}

public enum MarkdownBlockKind: String, Equatable, Sendable {
    case fencedCode
    case horizontalRule
    case blank
    case heading
    case prose
}

public struct MarkdownBlock: Equatable, Sendable {
    public let kind: MarkdownBlockKind
    public let text: String
    public let headingPrefix: String

    public init(kind: MarkdownBlockKind, text: String, headingPrefix: String = "") {
        self.kind = kind
        self.text = text
        self.headingPrefix = headingPrefix
    }

    public var isTranslatable: Bool {
        kind == .heading || kind == .prose
    }

    public var renderedOriginal: String {
        headingPrefix + text
    }
}

// MARK: - Pure Markdown / PDF / BYOK Helpers

public enum DocumentMarkdownPipeline {
    public static func polishSystemPrompt(_ lang: AppLanguage) -> String {
        L10n.t(
            "你是专业的文档排版精修助手。请仅修复原文因 PDF 抽取或 OCR 产生的错误断行、多余空格、错乱标题层级和损坏的 Markdown 表格结构；保持原意与所有专有名词不变，绝不删减内容，绝不改动代码块（```），直接返回精修后的 Markdown 正文，不要添加任何解释。",
            "You are a precise document formatting assistant. Fix broken PDF/OCR line wraps, stray spaces, heading hierarchy, and malformed Markdown tables. Preserve all meaning, terminology, and fenced code blocks (```) verbatim. Return only the cleaned Markdown without commentary.",
            lang
        )
    }

    public static let scannedPDFThresholdCharsPerPage: Double = 45.0

    /// Splits Markdown into structured blocks keeping fenced code blocks and horizontal rules intact.
    public static func splitTranslatableBlocks(_ markdown: String) -> [MarkdownBlock] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [MarkdownBlock] = []
        var proseBuffer: [String] = []
        var codeBuffer: [String] = []
        var inCodeFence = false
        var fenceToken = ""

        func flushProse() {
            guard !proseBuffer.isEmpty else { return }
            let joined = proseBuffer.joined(separator: "\n")
            blocks.append(MarkdownBlock(kind: .prose, text: joined))
            proseBuffer.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if inCodeFence {
                codeBuffer.append(line)
                if trimmed.hasPrefix(fenceToken) {
                    blocks.append(MarkdownBlock(kind: .fencedCode, text: codeBuffer.joined(separator: "\n")))
                    codeBuffer.removeAll()
                    inCodeFence = false
                    fenceToken = ""
                }
                continue
            }

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushProse()
                inCodeFence = true
                fenceToken = String(trimmed.prefix(3))
                codeBuffer.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushProse()
                blocks.append(MarkdownBlock(kind: .blank, text: ""))
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushProse()
                blocks.append(MarkdownBlock(kind: .horizontalRule, text: line))
                continue
            }

            if let match = trimmed.range(of: #"^(#{1,6})\s+(.+)$"#, options: .regularExpression) {
                flushProse()
                let whole = String(trimmed[match])
                let level = whole.prefix(while: { $0 == "#" }).count
                let prefix = String(repeating: "#", count: level) + " "
                let content = whole.dropFirst(level).trimmingCharacters(in: .whitespaces)
                blocks.append(MarkdownBlock(kind: .heading, text: content, headingPrefix: prefix))
                continue
            }

            proseBuffer.append(line)
        }

        if inCodeFence && !codeBuffer.isEmpty {
            blocks.append(MarkdownBlock(kind: .fencedCode, text: codeBuffer.joined(separator: "\n")))
        }
        flushProse()
        return blocks
    }

    /// Groups Markdown blocks into chunks up to `maxChars` without splitting fenced code blocks.
    public static func chunkMarkdownForPolish(_ markdown: String, maxChars: Int = 3600) -> [String] {
        let limit = max(200, maxChars)
        let blocks = splitTranslatableBlocks(markdown)
        guard !blocks.isEmpty else { return [] }

        var chunks: [String] = []
        var current: [String] = []
        var currentLen = 0

        func flush() {
            let joined = current.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty {
                chunks.append(joined)
            }
            current.removeAll()
            currentLen = 0
        }

        for block in blocks {
            let raw = block.renderedOriginal
            let addLen = raw.count + (current.isEmpty ? 0 : 1)
            if !current.isEmpty && currentLen + addLen > limit {
                flush()
            }
            current.append(raw)
            currentLen += raw.count + 1
        }
        flush()
        return chunks
    }

    /// Assembles translated or bilingual Markdown while keeping code blocks and rules untouched.
    public static func assembleTranslated(
        blocks: [MarkdownBlock],
        translations: [Int: String],
        mode: DocumentTranslateMode
    ) -> String {
        guard mode != .off else {
            return blocks.map(\.renderedOriginal).joined(separator: "\n")
        }

        var output: [String] = []
        for (idx, block) in blocks.enumerated() {
            guard block.isTranslatable else {
                output.append(block.renderedOriginal)
                continue
            }
            let rawTr = (translations[idx] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if rawTr.isEmpty || rawTr == block.text.trimmingCharacters(in: .whitespacesAndNewlines) {
                output.append(block.renderedOriginal)
                continue
            }

            switch mode {
            case .off:
                output.append(block.renderedOriginal)
            case .translatedOnly:
                if block.kind == .heading {
                    let cleanTr = rawTr.replacingOccurrences(of: "\n", with: " ")
                    output.append(block.headingPrefix + cleanTr)
                } else {
                    output.append(rawTr)
                }
            case .bilingual:
                if block.kind == .heading {
                    let cleanTr = rawTr.replacingOccurrences(of: "\n", with: " ")
                    output.append("\(block.headingPrefix)\(block.text) / \(cleanTr)")
                } else {
                    output.append(block.renderedOriginal)
                    let quoted = rawTr
                        .replacingOccurrences(of: "\r\n", with: "\n")
                        .split(separator: "\n", omittingEmptySubsequences: false)
                        .map { line -> String in
                            let s = String(line)
                            return s.trimmingCharacters(in: .whitespaces).isEmpty ? ">" : "> \(s)"
                        }
                        .joined(separator: "\n")
                    output.append(quoted)
                }
            }
        }
        return output.joined(separator: "\n")
    }

    /// Pure PDF text extraction via PDFKit for selectable PDFs (works on both Full and Lite).
    public static func extractPDFTextWithPDFKit(at url: URL) -> (markdown: String, pageCount: Int, avgCharsPerPage: Double) {
        guard let doc = PDFDocument(url: url) else {
            return ("", 0, 0)
        }
        let count = doc.pageCount
        guard count > 0 else { return ("", 0, 0) }

        var pages: [String] = []
        var totalChars = 0
        for i in 0..<count {
            guard let page = doc.page(at: i), let raw = page.string else { continue }
            let cleaned = raw
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                pages.append(cleaned)
                totalChars += cleaned.count
            }
        }
        let avg = Double(totalChars) / Double(count)
        let markdown = pages.joined(separator: "\n\n---\n\n")
        return (markdown, count, avg)
    }

    public static func shouldUseVisualOCRForPDF(
        avgCharsPerPage: Double,
        framework: DocumentParseFramework,
        isLite: Bool
    ) -> Bool {
        if isLite { return false }
        switch framework {
        case .nativeFast, .markitdown, .docling:
            return false
        case .picktypeVLM:
            return true
        case .auto:
            return avgCharsPerPage < scannedPDFThresholdCharsPerPage
        }
    }

    /// Calls an OpenAI-compatible `/chat/completions` endpoint for BYOK AI layout polishing.
    public static func callBYOKChatCompletion(
        baseURL: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        userContent: String
    ) async throws -> String {
        let trimmedBase = baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString = trimmedBase.hasSuffix("/chat/completions")
            ? trimmedBase
            : "\(trimmedBase)/chat/completions"
        guard let url = URL(string: endpointString), !trimmedBase.isEmpty else {
            throw DocumentConverterError.pdfRenderFailed(L10n.now(
                "无效的 API 接口地址：\(baseURL)",
                "Invalid API base URL: \(baseURL)"
            ))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let payload: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userContent],
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let detail = String(data: data.prefix(240), encoding: .utf8) ?? ""
            throw DocumentConverterError.pdfRenderFailed("API \(code): \(detail)")
        }

        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw DocumentConverterError.pdfRenderFailed("API response missing choices[0].message.content")
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
