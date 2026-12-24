import Foundation

// MARK: - Importers for sources that are not plain word lists
//
// * Sogou cell dictionaries (.scel, binary UTF-16)
// * MeSH descriptors (NLM XML, downloaded on the user's machine; terms of use do not allow us to
//   redistribute a curated copy, so the app builds the tree locally)
// * TBX term bases (IATE exports and any other TBX file)

public enum SogouCellParser {
    /// Parses a `.scel` file. Returns nil when the data is not a cell dictionary.
    public static func parse(_ data: Data) -> (name: String, entries: [TermPackEntry])? {
        let bytes = [UInt8](data)
        guard bytes.count > 0x2628, bytes[0] == 0x40, bytes[1] == 0x15 else { return nil }
        func u16(_ i: Int) -> Int { i + 1 < bytes.count ? Int(bytes[i]) | Int(bytes[i + 1]) << 8 : 0 }
        func utf16(_ start: Int, _ length: Int) -> String {
            guard length > 0, start + length <= bytes.count else { return "" }
            var units: [UInt16] = []
            units.reserveCapacity(length / 2)
            var i = start
            while i + 1 < start + length {
                let unit = UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8
                if unit == 0 { break }
                units.append(unit)
                i += 2
            }
            return String(decoding: units, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let name = utf16(0x130, 0x338 - 0x130)
        var entries: [TermPackEntry] = []
        var seen = Set<String>()
        var pos = 0x2628
        while pos + 4 <= bytes.count {
            let same = u16(pos)
            let pinyinBytes = u16(pos + 2)
            pos += 4 + pinyinBytes
            guard same > 0, pos <= bytes.count else { break }
            for _ in 0..<same {
                guard pos + 2 <= bytes.count else { break }
                let wordLen = u16(pos)
                pos += 2
                let word = utf16(pos, wordLen)
                pos += wordLen
                guard pos + 2 <= bytes.count else { break }
                let extLen = u16(pos)
                let freq = extLen >= 2 ? u16(pos + 2) : 0
                pos += 2 + extLen
                if !word.isEmpty, seen.insert(word).inserted {
                    entries.append(TermPackEntry(term: word, weight: max(1, freq)))
                }
            }
        }
        return entries.isEmpty ? nil : (name, entries)
    }
}

/// Streams NLM's MeSH descriptor XML (≈300 MB) into a tree: category › first two tree levels.
public final class MeSHDescriptorParser: NSObject, XMLParserDelegate {
    private struct Record {
        var name = ""
        var trees: [String] = []
        var entryTerms: [String] = []
    }

    private var records: [Record] = []
    private var current: Record?
    private var stack: [String] = []
    private var text = ""

    /// Top MeSH categories by the letter that starts their tree numbers.
    public static let categories: [Character: (zh: String, en: String)] = [
        "A": ("解剖", "Anatomy"), "B": ("生物", "Organisms"), "C": ("疾病", "Diseases"),
        "D": ("化学品与药物", "Chemicals and drugs"), "E": ("检查与治疗", "Techniques and equipment"),
        "F": ("精神病学与心理学", "Psychiatry and psychology"), "G": ("现象与过程", "Phenomena and processes"),
        "H": ("学科与职业", "Disciplines and occupations"), "I": ("人类学、教育与社会", "Anthropology, education, sociology"),
        "J": ("技术、工业与农业", "Technology, industry, agriculture"), "K": ("人文学科", "Humanities"),
        "L": ("信息科学", "Information science"), "M": ("人群", "Named groups"), "N": ("卫生保健", "Health care"),
        "V": ("出版物类型", "Publication characteristics"), "Z": ("地理位置", "Geographicals"),
    ]

    public static func parse(fileURL: URL, includeCategories: Set<Character> = ["A", "C", "D", "E", "F", "G", "N"]) -> [TermPackEntry] {
        let delegate = MeSHDescriptorParser()
        guard let parser = XMLParser(contentsOf: fileURL) else { return [] }
        parser.delegate = delegate
        parser.parse()
        var nameByTree: [String: String] = [:]
        for record in delegate.records {
            for tree in record.trees { nameByTree[tree] = record.name }
        }
        var entries: [TermPackEntry] = []
        for record in delegate.records {
            guard let tree = record.trees.min(by: { $0.count < $1.count }), let letter = tree.first,
                  includeCategories.contains(letter), let category = categories[letter] else { continue }
            let parts = tree.split(separator: ".").map(String.init)
            var path = ["\(category.en)"]
            for depth in 1..<min(parts.count, 3) {
                let key = parts.prefix(depth).joined(separator: ".")
                if let folder = nameByTree[key] { path.append(folder) }
            }
            let aliases = record.entryTerms.filter { $0 != record.name && $0.count <= 48 }
            entries.append(TermPackEntry(term: record.name, aliases: Array(aliases.prefix(6)), weight: max(1, 40 - tree.count), path: path))
        }
        return entries
    }

    public func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        stack.append(elementName)
        text = ""
        if elementName == "DescriptorRecord" { current = Record() }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        defer { stack.removeLast() }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard current != nil else { return }
        let count = stack.count
        if elementName == "String", count >= 3 {
            let parent = stack[count - 2], grand = stack[count - 3]
            if parent == "DescriptorName", grand == "DescriptorRecord" { current?.name = value }
            if parent == "Term" { current?.entryTerms.append(value) }
        } else if elementName == "TreeNumber" {
            current?.trees.append(value)
        } else if elementName == "DescriptorRecord", let record = current {
            if !record.name.isEmpty { records.append(record) }
            current = nil
        }
        text = ""
    }
}

/// Streams a TBX (TermBase eXchange) file: one concept per `termEntry`/`conceptEntry`, its subject
/// field becomes the folder, every language's first term is kept.
public final class TBXParser: NSObject, XMLParserDelegate {
    private struct Concept {
        var domain = ""
        var terms: [String: String] = [:]
    }

    private var concepts: [Concept] = []
    private var current: Concept?
    private var lang = ""
    private var text = ""
    private var inSubjectField = false

    /// Entries per language (`en`, `fr`…), each with the other languages as targets.
    public static func parse(fileURL: URL, languages: Set<String>) -> [String: [TermPackEntry]] {
        let delegate = TBXParser()
        guard let parser = XMLParser(contentsOf: fileURL) else { return [:] }
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.parse()
        var out: [String: [TermPackEntry]] = [:]
        var seen: [String: Set<String>] = [:]
        for concept in delegate.concepts {
            let folders = concept.domain.split(whereSeparator: { $0 == ";" || $0 == "," }).map { $0.trimmingCharacters(in: .whitespaces) }
            let path = folders.first.map { [$0] } ?? []
            for (code, term) in concept.terms where languages.contains(code) {
                guard term.count <= 64, seen[code, default: []].insert(term.lowercased()).inserted else { continue }
                var targets = concept.terms
                targets.removeValue(forKey: code)
                out[code, default: []].append(TermPackEntry(term: term, weight: 1, path: path, targets: targets))
            }
        }
        return out
    }

    public func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        text = ""
        switch elementName {
        case "termEntry", "conceptEntry":
            current = Concept()
        case "langSet", "langSec":
            let raw = attributeDict["xml:lang"] ?? attributeDict["lang"] ?? ""
            lang = String(raw.lowercased().prefix(2))
        case "descrip":
            inSubjectField = attributeDict["type"] == "subjectField"
        default:
            break
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "term":
            if !lang.isEmpty, !value.isEmpty, current?.terms[lang] == nil { current?.terms[lang] = value }
        case "descrip":
            if inSubjectField, current?.domain.isEmpty == true { current?.domain = value }
            inSubjectField = false
        case "termEntry", "conceptEntry":
            if let concept = current, !concept.terms.isEmpty { concepts.append(concept) }
            current = nil
        default:
            break
        }
        text = ""
    }
}

/// Lists the dictionary-like files of a GitHub repository (one API call for the whole tree).
public struct GitHubRepoFile: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let size: Int
    public let rawURL: String
}

public enum GitHubRepoScanner {
    static let extensions = [".dict.yaml", ".txt", ".csv", ".tsv", ".json", ".scel", ".tbx", ".yaml"]

    /// `github.com/owner/repo[/tree/branch]` → owner, repo, branch.
    public static func parseRepo(_ input: String) -> (owner: String, repo: String, branch: String?)? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.lowercased().hasPrefix("http") { text = "https://" + text }
        guard let comps = URLComponents(string: text), comps.host?.lowercased().hasSuffix("github.com") == true else { return nil }
        let parts = comps.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let repo = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        let branch = parts.count >= 4 && parts[2] == "tree" ? parts[3] : nil
        return (parts[0], repo, branch)
    }

    public static func scan(_ input: String) async throws -> [GitHubRepoFile] {
        guard let ref = parseRepo(input) else {
            throw NSError(domain: "GitHubRepoScanner", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.now("不是 GitHub 仓库地址：\(input)", "Not a GitHub repository address: \(input)")])
        }
        var branch = ref.branch
        if branch == nil {
            let info = try await json("https://api.github.com/repos/\(ref.owner)/\(ref.repo)")
            branch = info["default_branch"] as? String ?? "main"
        }
        let tree = try await json("https://api.github.com/repos/\(ref.owner)/\(ref.repo)/git/trees/\(branch!)?recursive=1")
        let items = tree["tree"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard item["type"] as? String == "blob", let path = item["path"] as? String else { return nil }
            let low = path.lowercased()
            guard extensions.contains(where: { low.hasSuffix($0) }),
                  !low.contains("package"), !low.hasSuffix("requirements.txt"), !low.hasSuffix("license.txt"),
                  !low.contains(".github/") else { return nil }
            let size = item["size"] as? Int ?? 0
            guard size > 200 else { return nil }
            let encoded = path.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
            return GitHubRepoFile(path: path, size: size, rawURL: "https://raw.githubusercontent.com/\(ref.owner)/\(ref.repo)/\(branch!)/\(encoded)")
        }
        .sorted { $0.path < $1.path }
    }

    private static func json(_ url: String) async throws -> [String: Any] {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        var req = URLRequest(url: u, timeoutInterval: 20)
        req.setValue("LocalOCR-TermPack", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw NSError(domain: "GitHubRepoScanner", code: status, userInfo: [NSLocalizedDescriptionKey: status == 403 ? L10n.now("GitHub 暂时限制了查询次数，过一小时再试", "GitHub is limiting requests; try again in an hour") : L10n.now("GitHub 返回 \(status)", "GitHub returned \(status)")])
        }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
