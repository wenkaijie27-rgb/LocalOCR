import Foundation

public enum BatchEngineMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case auto
    case vision
    case mlx

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: "自动选择（推荐）"
        case .vision: "系统识别（最快）"
        case .mlx: "全部用本机模型"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .auto: L10n.t("自动选择（推荐）", "Automatic (recommended)", lang)
        case .vision: L10n.t("系统识别（最快）", "System recognition (fastest)", lang)
        case .mlx: L10n.t("全部用本机模型", "Local model for every page", lang)
        }
    }

    public var hint: String {
        switch self {
        case .auto: "普通页用系统识别，表格、公式和多栏页改用本机模型"
        case .vision: "全部用系统识别，最快"
        case .mlx: "每页都用本机模型识别版面，最慢，适合复杂扫描件"
        }
    }

    public func localizedHint(_ lang: AppLanguage) -> String {
        switch self {
        case .auto: L10n.t("普通页用系统识别，表格、公式和多栏页改用本机模型", "Plain pages use system recognition; tables, math and columns use the local model", lang)
        case .vision: L10n.t("全部用系统识别，最快", "System recognition for every page; fastest", lang)
        case .mlx: L10n.t("每页都用本机模型识别版面，最慢，适合复杂扫描件", "The local model reads the layout of every page; slowest, for complex scans", lang)
        }
    }
}

public enum BatchExportFormat: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case searchablePDF = "searchable_pdf"
    case markdown = "md"
    case translatedPDF = "translated_pdf"
    case translatedCBZ = "translated_cbz"
    case plainText = "txt"
    case docx = "docx"
    case html = "html"
    case json = "json"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .searchablePDF: "原文件 OCR（双层 PDF）"
        case .markdown: "Markdown (.md)"
        case .translatedPDF: "原位翻译 PDF（漫画/排版）"
        case .translatedCBZ: "漫画翻译包 (.cbz)"
        case .plainText: "纯文本 (.txt)"
        case .docx: "Word (.docx)"
        case .html: "网页 (.html)"
        case .json: "JSON (.json)"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .searchablePDF: L10n.t("原文件 OCR（双层 PDF）", "Searchable Dual-Layer PDF", lang)
        case .markdown: "Markdown (.md)"
        case .translatedPDF: L10n.t("原位翻译 PDF（漫画/排版）", "Translated PDF (Manga/Layout)", lang)
        case .translatedCBZ: L10n.t("漫画翻译包 (.cbz)", "Translated Manga (.cbz)", lang)
        case .plainText: L10n.t("纯文本 (.txt)", "Plain Text (.txt)", lang)
        case .docx: "Word (.docx)"
        case .html: L10n.t("网页 (.html)", "Web Page (.html)", lang)
        case .json: "JSON (.json)"
        }
    }

    public var shortBadge: String {
        switch self {
        case .searchablePDF: L10n.now("双层 PDF", "Dual PDF")
        case .markdown: "MD"
        case .translatedPDF: L10n.now("翻译 PDF", "Transl. PDF")
        case .translatedCBZ: L10n.now("翻译 CBZ", "Transl. CBZ")
        case .plainText: "TXT"
        case .docx: "DOCX"
        case .html: "HTML"
        case .json: "JSON"
        }
    }
}

public enum BatchFileStatus: Equatable, Sendable {
    case queued
    case running(currentPage: Int, totalPages: Int)
    case done(elapsedSec: Double, outputs: [BatchOutputFile])
    case error(String)

    public var isFinished: Bool {
        switch self {
        case .done, .error: true
        case .queued, .running: false
        }
    }
}

public struct BatchOutputFile: Equatable, Hashable, Sendable, Identifiable {
    public var id: String { path }
    public let name: String
    public let path: String

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

public struct BatchQueueItem: Identifiable, Equatable, Sendable {
    public var id: String { sourceURL.path }
    public let sourceURL: URL
    public var status: BatchFileStatus

    public var fileName: String { sourceURL.lastPathComponent }
    public var isPDF: Bool { sourceURL.pathExtension.lowercased() == "pdf" }
    public var isCBZ: Bool { sourceURL.pathExtension.lowercased() == "cbz" }

    public init(sourceURL: URL, status: BatchFileStatus = .queued) {
        self.sourceURL = sourceURL
        self.status = status
    }
}

public struct BatchRunningProgress: Equatable, Sendable {
    public let completedFiles: Int
    public let totalFiles: Int
    public let currentFile: String
    public let currentPage: Int
    public let totalPages: Int
    public let overallPercent: Int
    public let currentEngine: String
    public let stage: String
    public let elapsedSec: Double
    public let etaSec: Double?

    public init(
        completedFiles: Int,
        totalFiles: Int,
        currentFile: String,
        currentPage: Int,
        totalPages: Int,
        overallPercent: Int,
        currentEngine: String,
        stage: String,
        elapsedSec: Double,
        etaSec: Double?
    ) {
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
        self.currentFile = currentFile
        self.currentPage = currentPage
        self.totalPages = totalPages
        self.overallPercent = overallPercent
        self.currentEngine = currentEngine
        self.stage = stage
        self.elapsedSec = elapsedSec
        self.etaSec = etaSec
    }
}

public enum BatchJobState: Equatable, Sendable {
    case idle
    case starting
    case running(BatchRunningProgress)
    case completed(completed: Int, total: Int, elapsedSec: Double, visionPages: Int, mlxPages: Int, outputSummary: String)
    case cancelled
    case failed(String)

    public var isRunning: Bool {
        switch self {
        case .starting, .running: true
        default: false
        }
    }
}
