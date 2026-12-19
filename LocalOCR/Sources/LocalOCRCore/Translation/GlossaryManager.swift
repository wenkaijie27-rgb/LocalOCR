import Foundation
import Observation

public struct GlossaryEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var source: String
    public var target: String

    public init(id: UUID = UUID(), source: String, target: String) {
        self.id = id
        self.source = source
        self.target = target
    }
}

/// One of the user's own term tables (「我的词库」). Stored as one JSON file in
/// `Library/My Lexicons/<name>.json`, so it can be opened, edited and shared from Finder.
public struct GlossaryProfile: LibraryDocument, Hashable {
    public let id: UUID
    public var name: String
    public var entries: [GlossaryEntry]
    public var updatedAt: Date?

    public init(id: UUID = UUID(), name: String, entries: [GlossaryEntry] = [], updatedAt: Date? = Date()) {
        self.id = id
        self.name = name
        self.entries = entries
        self.updatedAt = updatedAt
    }

    public func withNewID() -> GlossaryProfile {
        GlossaryProfile(name: name, entries: entries.map { GlossaryEntry(source: $0.source, target: $0.target) }, updatedAt: Date())
    }
}

@MainActor
@Observable
public final class GlossaryStore {
    public private(set) var profiles: [GlossaryProfile] = []
    /// Files in the folder that could not be read (shown in the UI instead of being silently dropped).
    public private(set) var unreadableFiles: [URL] = []
    /// Bumped on every change, including reloads after the files were edited in Finder.
    public private(set) var revision: Int = 0

    @ObservationIgnored private var folder: LibraryFolder<GlossaryProfile>
    @ObservationIgnored private let legacyStoreURL: URL?

    public var directoryURL: URL { folder.directoryURL }

    public static var defaultDirectoryURL: URL {
        UserLibrary.defaultRootURL.appendingPathComponent(UserLibrary.glossariesFolder, isDirectory: true)
    }

    /// - Parameters:
    ///   - directoryURL: folder that holds one JSON file per table.
    ///   - legacyStoreURL: the old single `glossaries.json`; migrated into the folder once, then removed.
    public init(directoryURL: URL? = nil, legacyStoreURL: URL? = nil) {
        self.folder = LibraryFolder(directoryURL: directoryURL ?? Self.defaultDirectoryURL)
        self.legacyStoreURL = legacyStoreURL ?? (directoryURL == nil ? UserLibrary.appSupportURL.appendingPathComponent("glossaries.json") : nil)
        migrateLegacyStoreIfNeeded()
        reload()
    }

    public func activeProfile(idString: String) -> GlossaryProfile? {
        let trimmed = idString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let uuid = UUID(uuidString: trimmed) else { return nil }
        return profiles.first { $0.id == uuid }
    }

    public func profile(_ id: UUID) -> GlossaryProfile? { profiles.first { $0.id == id } }

    public func fileURL(for id: UUID) -> URL? { folder.fileURL(for: id) }

    // MARK: - Files

    /// Re-reads the folder if a file was added, edited or removed outside the app. Returns true when it changed.
    @discardableResult
    public func reloadIfChanged() -> Bool {
        guard folder.hasChangedOnDisk() else { return false }
        reload()
        return true
    }

    private func reload() {
        let loaded = folder.loadAll()
        profiles = loaded.items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        unreadableFiles = loaded.unreadable
        revision += 1
    }

    private func persist(_ profile: GlossaryProfile) {
        var stamped = profile
        stamped.updatedAt = Date()
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = stamped
        } else {
            profiles.append(stamped)
        }
        _ = try? folder.write(stamped)
        revision += 1
    }

    private func mutate(_ id: UUID, _ change: (inout GlossaryProfile) -> Void) {
        guard var profile = profiles.first(where: { $0.id == id }) else { return }
        change(&profile)
        persist(profile)
    }

    public func revealInFinder(_ id: UUID? = nil) {
        if let id, let url = folder.fileURL(for: id) {
            UserLibrary.reveal(url)
        } else {
            UserLibrary.openFolder(directoryURL)
        }
    }

    // MARK: - Tables

    @discardableResult
    public func addProfile(name: String, entries: [GlossaryEntry] = []) -> GlossaryProfile {
        let profile = GlossaryProfile(name: uniqueName(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "新建词库" : name), entries: entries)
        persist(profile)
        return profile
    }

    public func renameProfile(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        mutate(id) { $0.name = clean }
    }

    @discardableResult
    public func duplicateProfile(_ id: UUID, copySuffix: String = " 副本") -> GlossaryProfile? {
        guard let source = profile(id) else { return nil }
        var copy = source.withNewID()
        copy.name = uniqueName(source.name + copySuffix)
        persist(copy)
        return copy
    }

    /// Moves the table's file to the Trash. The returned deletion puts it back.
    public func deleteProfile(id: UUID, message: String = "") -> UndoableDeletion? {
        guard let removed = profile(id) else { return nil }
        let moved = try? folder.trash(id)
        profiles.removeAll { $0.id == id }
        revision += 1
        return UndoableDeletion(message: message.isEmpty ? removed.name : message) { [weak self] in
            guard let self else { return false }
            if let moved, (try? UserLibrary.restore(from: moved.trashed, to: moved.original)) != nil {
                self.reload()
            } else {
                self.persist(removed)
            }
            return true
        }
    }

    private func uniqueName(_ base: String) -> String {
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = clean
        var n = 2
        while profiles.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            name = "\(clean) \(n)"
            n += 1
        }
        return name
    }

    // MARK: - Entries

    public func addEntry(profileID: UUID, source: String, target: String) {
        let cleanSrc = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTgt = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSrc.isEmpty else { return }
        mutate(profileID) { profile in
            if let existing = profile.entries.firstIndex(where: { $0.source.caseInsensitiveCompare(cleanSrc) == .orderedSame }) {
                profile.entries[existing].source = cleanSrc
                profile.entries[existing].target = cleanTgt
            } else {
                profile.entries.append(GlossaryEntry(source: cleanSrc, target: cleanTgt))
            }
        }
    }

    public func updateEntry(profileID: UUID, entryID: UUID, source: String, target: String) {
        let cleanSrc = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSrc.isEmpty else { return }
        mutate(profileID) { profile in
            guard let idx = profile.entries.firstIndex(where: { $0.id == entryID }) else { return }
            profile.entries[idx].source = cleanSrc
            profile.entries[idx].target = target.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    public func removeEntry(profileID: UUID, entryID: UUID) {
        _ = removeEntries(profileID: profileID, entryIDs: [entryID])
    }

    /// Removes entries and returns an undo that puts them back at their old positions.
    public func removeEntries(profileID: UUID, entryIDs: Set<UUID>, message: String = "") -> UndoableDeletion? {
        guard let before = profile(profileID) else { return nil }
        let removed = before.entries.filter { entryIDs.contains($0.id) }
        guard !removed.isEmpty else { return nil }
        mutate(profileID) { $0.entries.removeAll { entryIDs.contains($0.id) } }
        return UndoableDeletion(message: message) { [weak self] in
            guard let self, self.profile(profileID) != nil else { return false }
            self.mutate(profileID) { profile in
                let keep = Set(profile.entries.map(\.id))
                profile.entries = before.entries.filter { keep.contains($0.id) || entryIDs.contains($0.id) }
            }
            return true
        }
    }

    // MARK: - Import / export

    /// Imports `source,target` rows (CSV or TSV) into a table. Returns the number of rows read.
    public func importCSV(from url: URL, into profileID: UUID) throws -> Int {
        let rows = try Self.readRows(from: url)
        mutate(profileID) { profile in
            for (src, tgt) in rows {
                if let existing = profile.entries.firstIndex(where: { $0.source.caseInsensitiveCompare(src) == .orderedSame }) {
                    profile.entries[existing].target = tgt
                } else {
                    profile.entries.append(GlossaryEntry(source: src, target: tgt))
                }
            }
        }
        return rows.count
    }

    /// Imports a whole table from a `.json` file (a table exported by this app) or a `.csv`/`.tsv`/`.txt` file.
    @discardableResult
    public func importProfile(from url: URL) throws -> GlossaryProfile {
        if url.pathExtension.lowercased() == "json",
           let data = try? Data(contentsOf: url),
           let decoded = try? LibraryFolder<GlossaryProfile>.decoder.decode(GlossaryProfile.self, from: data) {
            var copy = profiles.contains(where: { $0.id == decoded.id }) ? decoded.withNewID() : decoded
            copy.name = uniqueName(decoded.name)
            persist(copy)
            return copy
        }
        let rows = try Self.readRows(from: url)
        guard !rows.isEmpty else {
            throw NSError(domain: "Glossary", code: 3, userInfo: [NSLocalizedDescriptionKey: "\(url.lastPathComponent): no terms found"])
        }
        return addProfile(name: url.deletingPathExtension().lastPathComponent, entries: rows.map { GlossaryEntry(source: $0.0, target: $0.1) })
    }

    public func exportCSV(profileID: UUID, to url: URL) throws {
        guard let profile = profile(profileID) else { return }
        var lines = ["source,target"]
        for entry in profile.entries {
            lines.append("\(Self.csvEscape(entry.source)),\(Self.csvEscape(entry.target))")
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    public func exportJSON(profileID: UUID, to url: URL) throws {
        guard let profile = profile(profileID) else { return }
        try LibraryFolder<GlossaryProfile>.encoder.encode(profile).write(to: url, options: .atomic)
    }

    public func formattedPrompt(forIDString idString: String) -> String {
        guard let profile = activeProfile(idString: idString) else { return "" }
        let pairs = profile.entries.compactMap { entry -> String? in
            let src = entry.source.trimmingCharacters(in: .whitespacesAndNewlines)
            let tgt = entry.target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !src.isEmpty else { return nil }
            return tgt.isEmpty ? src : "\(src) -> \(tgt)"
        }
        guard !pairs.isEmpty else { return "" }
        let joined = pairs.joined(separator: "; ")
        return joined.count > 1200 ? String(joined.prefix(1200)) : joined
    }

    /// Settings-backup import: tables are matched by id or name and merged entry by entry.
    public func mergeImportedProfiles(_ imported: [GlossaryProfile]) -> Int {
        var count = 0
        for incoming in imported {
            if let existing = profiles.first(where: { $0.id == incoming.id || $0.name.caseInsensitiveCompare(incoming.name) == .orderedSame }) {
                mutate(existing.id) { profile in
                    for entry in incoming.entries {
                        let src = entry.source.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !src.isEmpty else { continue }
                        let tgt = entry.target.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let idx = profile.entries.firstIndex(where: { $0.source.caseInsensitiveCompare(src) == .orderedSame }) {
                            profile.entries[idx].target = tgt
                        } else {
                            profile.entries.append(GlossaryEntry(source: src, target: tgt))
                        }
                    }
                }
            } else {
                persist(incoming)
            }
            count += 1
        }
        return count
    }

    // MARK: - Legacy migration

    private struct LegacyPayload: Codable {
        var profiles: [GlossaryProfile]
    }

    /// Moves the old single-file store into one file per table, splitting the sentence-like rows the
    /// early terms.txt migration produced into real terms, then removes the old file.
    private func migrateLegacyStoreIfNeeded() {
        guard let legacyStoreURL, FileManager.default.fileExists(atPath: legacyStoreURL.path) else { return }
        guard let data = try? Data(contentsOf: legacyStoreURL),
              let decoded = try? JSONDecoder().decode(LegacyPayload.self, from: data) else { return }
        var writer = LibraryFolder<GlossaryProfile>(directoryURL: directoryURL)
        _ = writer.loadAll()
        for var profile in decoded.profiles {
            if profile.entries.isEmpty && (profile.name == "默认专业术语" || profile.name == "漫画角色与专有名词") {
                continue // untouched seed tables
            }
            if profile.name.contains("terms.txt") {
                profile.name = profile.name.replacingOccurrences(of: "(terms.txt)", with: "")
                    .replacingOccurrences(of: "terms.txt", with: "")
                    .trimmingCharacters(in: .whitespaces)
            }
            profile.entries = Self.cleanedEntries(profile.entries)
            do {
                try writer.write(profile)
            } catch {
                return // keep the legacy file; try again next launch
            }
        }
        try? FileManager.default.removeItem(at: legacyStoreURL)
    }

    /// Splits list-like and sentence-like rows into individual terms; drops common words.
    static func cleanedEntries(_ entries: [GlossaryEntry]) -> [GlossaryEntry] {
        var out: [GlossaryEntry] = []
        var seen = Set<String>()
        for entry in entries {
            let pieces: [String]
            if entry.target.isEmpty && Self.looksLikeList(entry.source) {
                pieces = Self.splitTerms(entry.source)
            } else {
                pieces = [entry.source]
            }
            for piece in pieces {
                let clean = Self.stripFillers(piece)
                guard clean.count >= 2, clean.count <= 40, !Self.looksLikeSentence(clean), !Self.isListHeading(clean) else { continue }
                guard LexiconTermness.score(clean) >= 0.2 else { continue }
                guard seen.insert(clean.lowercased()).inserted else { continue }
                out.append(pieces.count == 1 ? GlossaryEntry(id: entry.id, source: clean, target: entry.target) : GlossaryEntry(source: clean, target: ""))
            }
        }
        return out
    }

    private static let separators = CharacterSet(charactersIn: "、，,；;。/／：:\n")

    static func looksLikeList(_ text: String) -> Bool {
        text.unicodeScalars.contains { separators.contains($0) } || text.count > 12
    }

    /// "医学的术语", "以下词汇" — headings of a list, not terms.
    static func isListHeading(_ text: String) -> Bool {
        ["术语", "词汇", "名词", "专业词", "关键词"].contains { text.hasSuffix($0) } && text.count > 2
    }

    static func splitTerms(_ text: String) -> [String] {
        text.components(separatedBy: separators).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    static func stripFillers(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in ["以下是关于", "以下是", "关于", "包含", "包括", "例如", "如"] where s.hasPrefix(lead) && s.count > lead.count + 1 {
            s = String(s.dropFirst(lead.count))
            break
        }
        for tail in ["等术语", "等词汇", "等名词", "等"] where s.hasSuffix(tail) && s.count > tail.count + 1 {
            s = String(s.dropLast(tail.count))
            break
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "：:")))
    }

    /// CJK phrases of 8+ characters that contain a structural particle are sentences, not terms.
    static func looksLikeSentence(_ text: String) -> Bool {
        let cjk = text.unicodeScalars.filter { LexiconTokenEstimator.isCJK($0) }.count
        guard cjk >= 8 else { return false }
        return ["的", "是", "了", "和", "在"].contains { text.contains($0) }
    }

    // MARK: - CSV helpers

    static func readRows(from url: URL) throws -> [(String, String)] {
        let raw = try String(contentsOf: url, encoding: .utf8)
        var rows: [(String, String)] = []
        for (lineIdx, line) in raw.components(separatedBy: .newlines).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let cols = trimmed.contains("\t") ? trimmed.components(separatedBy: "\t") : parseCSVRow(trimmed)
            guard !cols.isEmpty else { continue }
            let src = cols[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let tgt = cols.count >= 2 ? cols[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if lineIdx == 0 && (src.lowercased() == "source" || src == "原文" || src == "术语") { continue }
            guard !src.isEmpty else { continue }
            rows.append((src, tgt))
        }
        return rows
    }

    private static func parseCSVRow(_ row: String) -> [String] {
        var result: [String] = []
        var cur = ""
        var inQuotes = false
        var idx = row.startIndex
        while idx < row.endIndex {
            let ch = row[idx]
            if ch == "\"" {
                let next = row.index(after: idx)
                if inQuotes && next < row.endIndex && row[next] == "\"" {
                    cur.append("\"")
                    idx = row.index(after: next)
                    continue
                }
                inQuotes.toggle()
            } else if ch == "," && !inQuotes {
                result.append(cur)
                cur = ""
            } else {
                cur.append(ch)
            }
            idx = row.index(after: idx)
        }
        result.append(cur)
        return result
    }

    private static func csvEscape(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") {
            return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return raw
    }
}
