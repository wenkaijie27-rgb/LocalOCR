import Foundation

public enum TermPackCategory: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case all
    case techAI
    case medical
    case legal
    case finance
    case industry
    case peoplePlaces
    case custom

    public var id: String { rawValue }

    public static var downloadableAndCustomCases: [TermPackCategory] {
        [.techAI, .medical, .legal, .finance, .industry, .peoplePlaces, .custom]
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .all: L10n.t("全部分类", "All Domains", lang)
        case .techAI: L10n.t("计算机 · AI", "Tech & AI", lang)
        case .medical: L10n.t("医学医药", "Medical", lang)
        case .legal: L10n.t("法律法学", "Legal", lang)
        case .finance: L10n.t("财经金融", "Finance", lang)
        case .industry: L10n.t("工业 · 制造", "Industry & Auto", lang)
        case .peoplePlaces: L10n.t("人名 · 地名", "People & Places", lang)
        case .custom: L10n.t("自定义导入", "Custom Imported", lang)
        }
    }

    public var systemImage: String {
        switch self {
        case .all: "square.grid.2x2"
        case .techAI: "cpu"
        case .medical: "cross.case.fill"
        case .legal: "scale.3d"
        case .finance: "chart.line.uptrend.xyaxis"
        case .industry: "car.fill"
        case .peoplePlaces: "person.2.fill"
        case .custom: "tray.and.arrow.down.fill"
        }
    }
}

public enum TermPackSourceFormat: String, Codable, Sendable {
    case thuoclTSV
    case pipeTable
    case plainText
    case csv
    case json
}

public struct TermPackEntry: Codable, Hashable, Sendable {
    public var term: String
    public var aliases: [String]
    public var weight: Int
    /// Optional sub-folders inside the pack for the lexicon tree (e.g. ["内科学", "心血管", "电生理"]).
    public var path: [String]?
    /// Optional per-language translations (`{"en": "AF ablation"}`) used by the translation lexicon.
    public var targets: [String: String]?

    public init(term: String, aliases: [String] = [], weight: Int = 100, path: [String]? = nil, targets: [String: String]? = nil) {
        self.term = term
        self.aliases = aliases
        self.weight = weight
        self.path = path
        self.targets = targets
    }
}

public struct TermPackCatalogItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let nameZH: String
    public let nameEN: String
    public let category: TermPackCategory
    public let descriptionZH: String
    public let descriptionEN: String
    public let sourceRepo: String
    public let sourceURL: String
    public let downloadURL: String
    public let format: TermPackSourceFormat
    public let estimatedSizeText: String
    public let estimatedTermCount: Int
    public let license: String

    public var mirrorDownloadURL: String {
        "https://ghfast.top/\(downloadURL)"
    }

    public func localizedName(_ lang: AppLanguage) -> String {
        L10n.t(nameZH, nameEN, lang)
    }

    public func localizedDescription(_ lang: AppLanguage) -> String {
        L10n.t(descriptionZH, descriptionEN, lang)
    }
}

public struct InstalledTermPack: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var category: TermPackCategory
    public var sourceRepo: String
    public var sourceURL: String
    public var fileName: String
    public var termCount: Int
    public var sizeBytes: Int64
    public var installedAt: Date
    public var updatedAt: Date
    public var etag: String?
    public var isCustom: Bool

    public var formattedSize: String {
        if sizeBytes < 1024 {
            return "\(sizeBytes) B"
        } else if sizeBytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(sizeBytes) / 1024.0)
        }
        return String(format: "%.2f MB", Double(sizeBytes) / (1024.0 * 1024.0))
    }
}

public struct StoredTermPackPayload: Codable, Sendable {
    public var id: String
    public var name: String
    public var sourceRepo: String
    public var entries: [TermPackEntry]

    public init(id: String, name: String, sourceRepo: String, entries: [TermPackEntry]) {
        self.id = id
        self.name = name
        self.sourceRepo = sourceRepo
        self.entries = entries
    }
}

public enum TermPackCatalog {
    public static let curatedPacks: [TermPackCatalogItem] = [
        TermPackCatalogItem(
            id: "thuocl-it",
            nameZH: "清华 THUOCL · 计算机与 IT 词库",
            nameEN: "THUOCL · Computer Science & IT Lexicon",
            category: .techAI,
            descriptionZH: "清华大学自然语言处理实验室开源：涵盖软件工程、网络架构、操作系统、算法与互联网高频专词。",
            descriptionEN: "Tsinghua NLP open lexicon covering software engineering, networking, OS, algorithms, and IT terminology.",
            sourceRepo: "thunlp/THUOCL",
            sourceURL: "https://github.com/thunlp/THUOCL",
            downloadURL: "https://raw.githubusercontent.com/thunlp/THUOCL/master/data/THUOCL_IT.txt",
            format: .thuoclTSV,
            estimatedSizeText: "~301 KB",
            estimatedTermCount: 25500,
            license: "MIT / Academic"
        ),
        TermPackCatalogItem(
            id: "ai-glossary-mandarin",
            nameZH: "AI & 大模型中英双语专业术语表",
            nameEN: "AI & Deep Learning Bilingual Glossary",
            category: .techAI,
            descriptionZH: "源自 PapersWithCode 权威任务映射：包含 NLP、CV、Transformer、RLHF 等中英双语核心术语，极适合 AI 视频讲解与科研转写。",
            descriptionEN: "Curated English-Mandarin AI & Deep Learning terminology from PapersWithCode tasks and architectures.",
            sourceRepo: "eugenesiow/ai-glossary-mandarin",
            sourceURL: "https://github.com/eugenesiow/ai-glossary-mandarin",
            downloadURL: "https://raw.githubusercontent.com/eugenesiow/ai-glossary-mandarin/master/README.md",
            format: .pipeTable,
            estimatedSizeText: "~155 KB",
            estimatedTermCount: 1600,
            license: "MIT"
        ),
        TermPackCatalogItem(
            id: "cs-bilingual-glossary",
            nameZH: "计算机科学与网络安全双语词典",
            nameEN: "Computer Science & Security Glossary",
            category: .techAI,
            descriptionZH: "中英文对照计算机理论、编译原理、函数式编程与网络安全标准词汇表，纠偏中英夹杂技术讲座发音非常有效。",
            descriptionEN: "Bilingual Computer Science & Cybersecurity lexicon for mixed English-Chinese tech talks.",
            sourceRepo: "c4pr1c3/Computer-Science-Glossary",
            sourceURL: "https://github.com/c4pr1c3/Computer-Science-Glossary",
            downloadURL: "https://raw.githubusercontent.com/c4pr1c3/Computer-Science-Glossary/master/dict.textile",
            format: .pipeTable,
            estimatedSizeText: "~100 KB",
            estimatedTermCount: 2400,
            license: "GPL-3.0"
        ),
        TermPackCatalogItem(
            id: "thuocl-medical",
            nameZH: "清华 THUOCL · 医学与临床医药词库",
            nameEN: "THUOCL · Medical & Clinical Lexicon",
            category: .medical,
            descriptionZH: "收录解剖学、药理名称、临床疾病、检验指标与医疗器械专有名词，有效改善医学课程/问诊同音字错误。",
            descriptionEN: "Clinical medicine, pharmacology, pathology, and medical procedure lexicon.",
            sourceRepo: "thunlp/THUOCL",
            sourceURL: "https://github.com/thunlp/THUOCL",
            downloadURL: "https://raw.githubusercontent.com/thunlp/THUOCL/master/data/THUOCL_medical.txt",
            format: .thuoclTSV,
            estimatedSizeText: "~302 KB",
            estimatedTermCount: 18500,
            license: "MIT / Academic"
        ),
        TermPackCatalogItem(
            id: "thuocl-law",
            nameZH: "清华 THUOCL · 法律法学专业词库",
            nameEN: "THUOCL · Law & Jurisprudence Lexicon",
            category: .legal,
            descriptionZH: "涵盖民商法、刑法、诉讼程序、法条专词与司法文书术语，大幅降低庭审与法考课程识别偏差。",
            descriptionEN: "Comprehensive Chinese legal, litigation, statutory, and compliance terminology.",
            sourceRepo: "thunlp/THUOCL",
            sourceURL: "https://github.com/thunlp/THUOCL",
            downloadURL: "https://raw.githubusercontent.com/thunlp/THUOCL/master/data/THUOCL_law.txt",
            format: .thuoclTSV,
            estimatedSizeText: "~271 KB",
            estimatedTermCount: 16200,
            license: "MIT / Academic"
        ),
        TermPackCatalogItem(
            id: "thuocl-finance",
            nameZH: "清华 THUOCL · 财经金融与证券词库",
            nameEN: "THUOCL · Finance & Markets Lexicon",
            category: .finance,
            descriptionZH: "涵盖宏观经济、投行财务、基金证券、财报分析与商业金融术语，适合财报电话会与商业访谈。",
            descriptionEN: "Macroeconomics, corporate finance, equities, and financial reporting terminology.",
            sourceRepo: "thunlp/THUOCL",
            sourceURL: "https://github.com/thunlp/THUOCL",
            downloadURL: "https://raw.githubusercontent.com/thunlp/THUOCL/master/data/THUOCL_caijing.txt",
            format: .thuoclTSV,
            estimatedSizeText: "~61 KB",
            estimatedTermCount: 4100,
            license: "MIT / Academic"
        ),
        TermPackCatalogItem(
            id: "thuocl-people",
            nameZH: "清华 THUOCL · 历史名人与人物专名词库",
            nameEN: "THUOCL · Historical Figures & Names Lexicon",
            category: .peoplePlaces,
            descriptionZH: "覆盖中国历代与近代知名人物姓名，显著改善人文社科与纪录片字幕中的人名错字。",
            descriptionEN: "Historical & cultural figure names for documentary and humanities transcription.",
            sourceRepo: "thunlp/THUOCL",
            sourceURL: "https://github.com/thunlp/THUOCL",
            downloadURL: "https://raw.githubusercontent.com/thunlp/THUOCL/master/data/THUOCL_lishimingren.txt",
            format: .thuoclTSV,
            estimatedSizeText: "~159 KB",
            estimatedTermCount: 11800,
            license: "MIT / Academic"
        ),
        TermPackCatalogItem(
            id: "thuocl-places",
            nameZH: "清华 THUOCL · 行政区划与地理地名词库",
            nameEN: "THUOCL · Geography & Place Names Lexicon",
            category: .peoplePlaces,
            descriptionZH: "覆盖全国省市县乡、自然山川及常见地名，减少新闻/旅游/外景会议中的地名同音误识。",
            descriptionEN: "Cities, administrative regions, and landmark geographical names.",
            sourceRepo: "thunlp/THUOCL",
            sourceURL: "https://github.com/thunlp/THUOCL",
            downloadURL: "https://raw.githubusercontent.com/thunlp/THUOCL/master/data/THUOCL_diming.txt",
            format: .thuoclTSV,
            estimatedSizeText: "~626 KB",
            estimatedTermCount: 43000,
            license: "MIT / Academic"
        ),
        TermPackCatalogItem(
            id: "thuocl-car",
            nameZH: "清华 THUOCL · 汽车工业与制造词库",
            nameEN: "THUOCL · Automotive & Manufacturing Lexicon",
            category: .industry,
            descriptionZH: "涵盖新能源汽车、动力总成、底盘工艺与汽车测评专有名词。",
            descriptionEN: "Automotive engineering, EV, powertrain, and vehicle review terminology.",
            sourceRepo: "thunlp/THUOCL",
            sourceURL: "https://github.com/thunlp/THUOCL",
            downloadURL: "https://raw.githubusercontent.com/thunlp/THUOCL/master/data/THUOCL_car.txt",
            format: .thuoclTSV,
            estimatedSizeText: "~32 KB",
            estimatedTermCount: 2200,
            license: "MIT / Academic"
        ),
    ]
}

public enum TermPackParser {
    public static func parse(raw: String, formatHint: TermPackSourceFormat? = nil) -> [TermPackEntry] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if formatHint == .json || trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let jsonEntries = parseJSON(trimmed), !jsonEntries.isEmpty {
                return deduplicate(jsonEntries)
            }
        }

        if formatHint == .thuoclTSV {
            return deduplicate(parseTHUOCLTSV(trimmed))
        }

        if formatHint == .pipeTable {
            return deduplicate(parsePipeTable(trimmed))
        }

        if formatHint == .csv {
            return deduplicate(parseCSVOrDelimited(trimmed))
        }

        // Auto-detect heuristic
        let sampleLines = trimmed.components(separatedBy: .newlines).prefix(25).map { $0.trimmingCharacters(in: .whitespaces) }
        let pipeCount = sampleLines.filter { $0.hasPrefix("|") }.count
        if pipeCount >= 3 {
            return deduplicate(parsePipeTable(trimmed))
        }
        let thuoclLikeCount = sampleLines.filter { line in
            let parts = line.split(whereSeparator: { $0 == "\t" })
            return parts.count >= 2 && Int(parts.last!.trimmingCharacters(in: .whitespaces)) != nil
        }.count
        if thuoclLikeCount >= 2 {
            return deduplicate(parseTHUOCLTSV(trimmed))
        }
        return deduplicate(parseCSVOrDelimited(trimmed))
    }

    private static func parseJSON(_ raw: String) -> [TermPackEntry]? {
        guard let data = raw.data(using: .utf8) else { return nil }
        if let payload = try? JSONDecoder().decode(StoredTermPackPayload.self, from: data), !payload.entries.isEmpty {
            return payload.entries
        }
        if let arr = try? JSONDecoder().decode([TermPackEntry].self, from: data), !arr.isEmpty {
            return arr
        }
        if let strArr = try? JSONDecoder().decode([String].self, from: data), !strArr.isEmpty {
            return strArr.map { TermPackEntry(term: $0) }
        }
        if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            return dict.map { TermPackEntry(term: $0.value, aliases: [$0.key], weight: 200) }
        }
        return nil
    }

    private static func parseTHUOCLTSV(_ raw: String) -> [TermPackEntry] {
        var entries: [TermPackEntry] = []
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            let parts = trimmed.split(whereSeparator: { $0 == "\t" || $0 == " " })
            guard let termRaw = parts.first else { continue }
            let term = String(termRaw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty else { continue }
            let freq = parts.count >= 2 ? (Int(String(parts[1]).trimmingCharacters(in: .whitespaces)) ?? 100) : 100
            entries.append(TermPackEntry(term: term, aliases: [], weight: max(1, freq)))
        }
        return entries
    }

    private static func parsePipeTable(_ raw: String) -> [TermPackEntry] {
        var entries: [TermPackEntry] = []
        let skipHeaders: Set<String> = ["english", "mandarin", "chinese", "datasets", "subtasks", "term", "source", "target", "英文", "中文"]
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("|") else { continue }
            // Skip separator lines like |---|---|
            let noBars = trimmed.replacingOccurrences(of: "|", with: "").trimmingCharacters(in: .whitespaces)
            if noBars.isEmpty || noBars.allSatisfy({ $0 == "-" || $0 == ":" || $0 == " " }) { continue }
            // Skip index header rows like |"A 开头":#a|
            if trimmed.contains(":#") { continue }

            let rawCells = trimmed.split(separator: "|", omittingEmptySubsequences: false)
            for (colIdx, rawCell) in rawCells.enumerated() {
                if colIdx == 0 || colIdx == rawCells.count - 1 { continue }
                var cell = stripMarkupLinks(String(rawCell)).trimmingCharacters(in: .whitespacesAndNewlines)
                if cell.isEmpty { continue }
                if Int(cell) != nil { continue } // numeric Datasets column
                if skipHeaders.contains(cell.lowercased()) { continue }
                // Clean trailing punctuation like "："
                cell = cell.trimmingCharacters(in: CharacterSet(charactersIn: "：:，,;；"))
                let subTerms = cell.components(separatedBy: CharacterSet(charactersIn: "/／"))
                for sub in subTerms {
                    let clean = sub.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard clean.count >= 2 && clean.count <= 64 else { continue }
                    entries.append(TermPackEntry(term: clean, aliases: [], weight: colIdx == 1 ? 150 : 120))
                }
            }
        }
        return entries
    }

    private static func parseCSVOrDelimited(_ raw: String) -> [TermPackEntry] {
        var entries: [TermPackEntry] = []
        let skipFirst: Set<String> = ["term", "word", "source", "原文", "术语", "词汇"]
        for (idx, line) in raw.components(separatedBy: .newlines).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasPrefix("//") else { continue }

            // Explicit wrong=>correct pair
            if let arrowRange = trimmed.range(of: "=>") ?? trimmed.range(of: "->") {
                let left = String(trimmed[..<arrowRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let right = String(trimmed[arrowRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !right.isEmpty {
                    entries.append(TermPackEntry(term: right, aliases: left.isEmpty ? [] : [left], weight: 250))
                }
                continue
            }

            // Comma / Chinese comma / semicolon list on a single line (e.g. pasted terms)
            let cols = trimmed.components(separatedBy: CharacterSet(charactersIn: ",，;；\t"))
                .map { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\""))) }
                .filter { !$0.isEmpty }
            guard !cols.isEmpty else { continue }
            if idx == 0 && skipFirst.contains(cols[0].lowercased()) { continue }

            if cols.count == 2 && (Int(cols[1]) != nil) {
                entries.append(TermPackEntry(term: cols[0], aliases: [], weight: Int(cols[1]) ?? 100))
            } else {
                for token in cols where token.count >= 2 && token.count <= 80 {
                    entries.append(TermPackEntry(term: token, aliases: [], weight: 100))
                }
            }
        }
        return entries
    }

    private static func stripMarkupLinks(_ raw: String) -> String {
        // Strip Markdown links [Text](url) -> Text
        var result = raw
        if let mdRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]+\)"#) {
            let range = NSRange(result.startIndex..., in: result)
            result = mdRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1")
        }
        // Strip Textile quotes/links
        result = result.replacingOccurrences(of: "\"", with: "")
        return result
    }

    private static func deduplicate(_ items: [TermPackEntry]) -> [TermPackEntry] {
        var map: [String: TermPackEntry] = [:]
        var orderedKeys: [String] = []
        for item in items {
            let clean = item.term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.count >= 2 else { continue }
            let key = clean.lowercased()
            if var existing = map[key] {
                if item.weight > existing.weight { existing.weight = item.weight }
                for alias in item.aliases where !alias.isEmpty && !existing.aliases.contains(alias) {
                    existing.aliases.append(alias)
                }
                map[key] = existing
            } else {
                var normalized = item
                normalized.term = clean
                map[key] = normalized
                orderedKeys.append(key)
            }
        }
        return orderedKeys
            .compactMap { map[$0] }
            .sorted { $0.weight > $1.weight }
    }
}
