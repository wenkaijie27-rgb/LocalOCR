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
    /// `term<TAB>frequency` (THUOCL): a frequency list, its head is everyday words.
    case thuoclTSV
    case pipeTable
    case plainText
    case csv
    case json
    /// Rime input-method dictionary: YAML header, `...`, then `term<TAB>pinyin<TAB>weight`.
    case rimeDict
    /// One term per line.
    case lineList

    /// Guesses the format from a file name (`.dict.yaml`, `.csv`, `.json`, `.md`…).
    public static func guess(fileName: String) -> TermPackSourceFormat? {
        let low = fileName.lowercased()
        if low.hasSuffix(".dict.yaml") || low.hasSuffix(".yaml") { return .rimeDict }
        if low.hasSuffix(".csv") { return .csv }
        if low.hasSuffix(".json") { return .json }
        if low.hasSuffix(".md") || low.hasSuffix(".textile") { return .pipeTable }
        return nil
    }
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

/// One downloadable term source of the online catalog (`Resources/lexicon/term_sources.json`).
public struct TermPackCatalogItem: Identifiable, Codable, Hashable, Sendable {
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
    /// `zh`, `en` or `zh-en`.
    public let language: String
    /// `dictionary` (every line is a term), `frequency` (a frequency-ranked word list) or `tree`
    /// (a curated pack whose terms sit in folders, from LocalOCR-Lexicons).
    public let kind: String
    /// Who curates it: `LocalOCR-Lexicons` for the app's own trees, empty for third-party lists.
    public let provider: String
    /// Domain id shared by the language variants of one tree (`medicine`, `computing`…).
    public let domain: String?
    /// Top folders and how many terms each holds, shown before installing.
    public let folders: [TermPackFolderCount]

    public init(
        id: String, nameZH: String, nameEN: String, category: TermPackCategory,
        descriptionZH: String, descriptionEN: String, sourceRepo: String, sourceURL: String,
        downloadURL: String, format: TermPackSourceFormat, estimatedSizeText: String,
        estimatedTermCount: Int, license: String, language: String = "zh", kind: String = "dictionary",
        provider: String = "", domain: String? = nil, folders: [TermPackFolderCount] = []
    ) {
        self.id = id
        self.nameZH = nameZH
        self.nameEN = nameEN
        self.category = category
        self.descriptionZH = descriptionZH
        self.descriptionEN = descriptionEN
        self.sourceRepo = sourceRepo
        self.sourceURL = sourceURL
        self.downloadURL = downloadURL
        self.format = format
        self.estimatedSizeText = estimatedSizeText
        self.estimatedTermCount = estimatedTermCount
        self.license = license
        self.language = language
        self.kind = kind
        self.provider = provider
        self.domain = domain
        self.folders = folders
    }

    private enum CodingKeys: String, CodingKey {
        case id, nameZH, nameEN, category, descriptionZH, descriptionEN, sourceRepo, sourceURL, downloadURL
        case format, estimatedSizeText, estimatedTermCount, license, language, kind, provider, domain, folders
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        nameZH = try c.decode(String.self, forKey: .nameZH)
        nameEN = try c.decodeIfPresent(String.self, forKey: .nameEN) ?? nameZH
        category = (try? c.decode(TermPackCategory.self, forKey: .category)) ?? .custom
        descriptionZH = try c.decodeIfPresent(String.self, forKey: .descriptionZH) ?? ""
        descriptionEN = try c.decodeIfPresent(String.self, forKey: .descriptionEN) ?? descriptionZH
        sourceRepo = try c.decodeIfPresent(String.self, forKey: .sourceRepo) ?? ""
        sourceURL = try c.decodeIfPresent(String.self, forKey: .sourceURL) ?? ""
        downloadURL = try c.decode(String.self, forKey: .downloadURL)
        format = (try? c.decode(TermPackSourceFormat.self, forKey: .format)) ?? .plainText
        estimatedSizeText = try c.decodeIfPresent(String.self, forKey: .estimatedSizeText) ?? ""
        estimatedTermCount = try c.decodeIfPresent(Int.self, forKey: .estimatedTermCount) ?? 0
        license = try c.decodeIfPresent(String.self, forKey: .license) ?? ""
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "zh"
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "dictionary"
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? ""
        domain = try c.decodeIfPresent(String.self, forKey: .domain)
        folders = (try? c.decodeIfPresent([TermPackFolderCount].self, forKey: .folders)) ?? []
    }

    public var isFrequencyList: Bool { kind == "frequency" || format == .thuoclTSV }
    /// A curated tree: installed with nothing checked, the user picks folders.
    public var isTree: Bool { kind == "tree" }
    public var isCurated: Bool { provider == TermPackCatalog.curatedProvider }

    /// Whether the source states an open licence (shown as a warning otherwise).
    public var hasDeclaredLicense: Bool {
        let low = license.lowercased()
        return !license.isEmpty && !low.contains("未声明") && !low.contains("unknown")
    }

    public var mirrorDownloadURL: String {
        "https://ghfast.top/\(downloadURL)"
    }

    public func localizedName(_ lang: AppLanguage) -> String {
        L10n.t(nameZH, nameEN, lang)
    }

    public func localizedDescription(_ lang: AppLanguage) -> String {
        L10n.t(descriptionZH, descriptionEN, lang)
    }

    public func localizedLanguage(_ lang: AppLanguage) -> String {
        TermPackCatalog.languageName(language, lang)
    }
}

/// One folder of a curated tree with its term count (`疾病 › 心血管系统疾病`, 412).
public struct TermPackFolderCount: Codable, Hashable, Sendable {
    public var path: String
    public var count: Int

    public init(path: String, count: Int) {
        self.path = path
        self.count = count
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
    /// Format it was parsed from; frequency lists get a capped default selection.
    public var format: TermPackSourceFormat?
    public var license: String?
    public var language: String?
    /// `tree` for curated folder packs (installed with nothing checked).
    public var kind: String?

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
    /// Online catalog: lives in its own repository so lexicons update without an app release.
    /// The app bundles a copy of the same file (`Resources/lexicon/term_sources.json`).
    public static let remoteURL = "https://raw.githubusercontent.com/wenkaijie27-rgb/LocalOCR-Lexicons/main/catalog.json"
    public static let curatedProvider = "LocalOCR-Lexicons"
    public static let curatedRepoURL = "https://github.com/wenkaijie27-rgb/LocalOCR-Lexicons"

    /// Languages a lexicon can be in, in the order the source page lists them: the ten every model
    /// of the app handles (Whisper, Apple Vision, Hy-MT, PaddleOCR-VL).
    public static let languageOrder = ["zh", "en", "ja", "ko", "fr", "de", "es", "pt", "it", "ru"]

    public static func languageName(_ code: String, _ lang: AppLanguage) -> String {
        switch code {
        case "zh": L10n.t("中文", "Chinese", lang)
        case "en": L10n.t("英文", "English", lang)
        case "ja": L10n.t("日文", "Japanese", lang)
        case "ko": L10n.t("韩文", "Korean", lang)
        case "fr": L10n.t("法文", "French", lang)
        case "de": L10n.t("德文", "German", lang)
        case "es": L10n.t("西班牙文", "Spanish", lang)
        case "pt": L10n.t("葡萄牙文", "Portuguese", lang)
        case "it": L10n.t("意大利文", "Italian", lang)
        case "ru": L10n.t("俄文", "Russian", lang)
        case "zh-en": L10n.t("中英对照", "Chinese–English", lang)
        default: code
        }
    }

    /// Languages the user works in, from their settings: the app language, the subtitle language and
    /// the translation target, plus English (names and abbreviations show up in every language).
    public static func preferredLanguages(appLanguage: AppLanguage, subtitle: String, translationTarget: String) -> [String] {
        var out: [String] = []
        func add(_ raw: String) {
            let code = raw.lowercased().hasPrefix("zh") ? "zh" : String(raw.lowercased().prefix(2))
            if languageOrder.contains(code), !out.contains(code) { out.append(code) }
        }
        add(appLanguage == .en ? "en" : "zh")
        if subtitle != "auto" { add(subtitle) }
        add(translationTarget)
        add("en")
        return languageOrder.filter { out.contains($0) }
    }

    private struct Document: Codable {
        var version: Int?
        var updated: String?
        var sources: [TermPackCatalogItem]
    }

    /// Catalog shipped inside the app.
    public static let builtIn: [TermPackCatalogItem] = loadBundled()

    public static func decode(_ data: Data) -> (items: [TermPackCatalogItem], updated: String?)? {
        guard let doc = try? JSONDecoder().decode(Document.self, from: data), !doc.sources.isEmpty else { return nil }
        return (doc.sources, doc.updated)
    }

    private static func loadBundled() -> [TermPackCatalogItem] {
        var urls: [URL] = []
        if let url = Bundle.main.url(forResource: "term_sources", withExtension: "json", subdirectory: "lexicon") { urls.append(url) }
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<5 {
            urls.append(dir.appendingPathComponent("Resources/lexicon/term_sources.json"))
            dir = dir.deletingLastPathComponent()
        }
        for url in urls {
            if let data = try? Data(contentsOf: url), let doc = decode(data) { return doc.items }
        }
        return []
    }

    /// Turns a GitHub page link (`github.com/o/r/blob/branch/path`) into its raw file link.
    public static func rawURL(from input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.lowercased().hasPrefix("http") { text = "https://" + text }
        guard var comps = URLComponents(string: text), let host = comps.host?.lowercased() else { return nil }
        if host == "github.com" {
            var parts = comps.path.split(separator: "/").map(String.init)
            if parts.count >= 5, parts[2] == "blob" || parts[2] == "raw" {
                parts.remove(at: 2)
                comps.host = "raw.githubusercontent.com"
                comps.path = "/" + parts.joined(separator: "/")
                comps.query = nil
            }
        }
        return comps.url
    }
}

public enum TermPackParser {
    public static func parse(raw: String, formatHint: TermPackSourceFormat? = nil) -> [TermPackEntry] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if formatHint == .rimeDict || (formatHint == nil && trimmed.contains("\n...\n") && trimmed.contains("name:")) {
            return deduplicate(parseRimeDict(trimmed))
        }

        if formatHint == .lineList {
            return deduplicate(parseLineList(trimmed))
        }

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

    private static func parseRimeDict(_ raw: String) -> [TermPackEntry] {
        var entries: [TermPackEntry] = []
        var inBody = !raw.contains("\n...")
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inBody {
                if trimmed == "..." { inBody = true }
                continue
            }
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            let cols = line.components(separatedBy: "\t")
            let term = cols[0].trimmingCharacters(in: .whitespaces)
            guard !term.isEmpty else { continue }
            let weight = cols.count >= 3 ? (Int(cols[2].trimmingCharacters(in: .whitespaces)) ?? 100) : 100
            entries.append(TermPackEntry(term: term, aliases: [], weight: max(1, weight)))
        }
        return entries
    }

    private static func parseLineList(_ raw: String) -> [TermPackEntry] {
        raw.components(separatedBy: .newlines).compactMap { line in
            let term = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, !term.hasPrefix("#"), term.count <= 80 else { return nil }
            return TermPackEntry(term: term, aliases: [], weight: 100)
        }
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
