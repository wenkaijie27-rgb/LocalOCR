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

public struct GlossaryProfile: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var entries: [GlossaryEntry]

    public init(id: UUID = UUID(), name: String, entries: [GlossaryEntry] = []) {
        self.id = id
        self.name = name
        self.entries = entries
    }
}

private struct GlossaryDiskPayload: Codable {
    var profiles: [GlossaryProfile]
}

@MainActor
@Observable
public final class GlossaryStore {
    public private(set) var profiles: [GlossaryProfile] = []
    private let storeURL: URL

    public static var defaultStoreURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("LocalOCR", isDirectory: true)
            .appendingPathComponent("glossaries.json")
    }

    public init(
        storeURL: URL? = nil,
        seedTranscribeBasePath: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Transcribe", isDirectory: true).path
    ) {
        self.storeURL = storeURL ?? Self.defaultStoreURL
        load(seedTranscribeBasePath: seedTranscribeBasePath)
    }

    public func activeProfile(idString: String) -> GlossaryProfile? {
        let trimmed = idString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let uuid = UUID(uuidString: trimmed) else { return nil }
        return profiles.first { $0.id == uuid }
    }

    @discardableResult
    public func addProfile(name: String) -> GlossaryProfile {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = GlossaryProfile(name: clean.isEmpty ? "新建术语库" : clean, entries: [])
        profiles.append(profile)
        save()
        return profile
    }

    public func deleteProfile(id: UUID) {
        profiles.removeAll { $0.id == id }
        save()
    }

    public func addEntry(profileID: UUID, source: String, target: String) {
        let cleanSrc = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTgt = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSrc.isEmpty else { return }
        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return }

        if let existingIdx = profiles[idx].entries.firstIndex(where: { $0.source.caseInsensitiveCompare(cleanSrc) == .orderedSame }) {
            profiles[idx].entries[existingIdx].source = cleanSrc
            profiles[idx].entries[existingIdx].target = cleanTgt
        } else {
            profiles[idx].entries.append(GlossaryEntry(source: cleanSrc, target: cleanTgt))
        }
        save()
    }

    public func removeEntry(profileID: UUID, entryID: UUID) {
        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        profiles[idx].entries.removeAll { $0.id == entryID }
        save()
    }

    public func importCSV(from url: URL, into profileID: UUID) throws -> Int {
        let raw = try String(contentsOf: url, encoding: .utf8)
        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return 0 }

        var added = 0
        for (lineIdx, line) in raw.components(separatedBy: .newlines).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            let cols = Self.parseCSVRow(trimmed)
            guard !cols.isEmpty else { continue }
            let src = cols[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let tgt = cols.count >= 2 ? cols[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if lineIdx == 0 && (src.lowercased() == "source" || src == "原文") {
                continue
            }
            guard !src.isEmpty else { continue }

            if let existing = profiles[idx].entries.firstIndex(where: { $0.source.caseInsensitiveCompare(src) == .orderedSame }) {
                profiles[idx].entries[existing].target = tgt
            } else {
                profiles[idx].entries.append(GlossaryEntry(source: src, target: tgt))
            }
            added += 1
        }
        save()
        return added
    }

    public func exportCSV(profileID: UUID, to url: URL) throws {
        guard let profile = profiles.first(where: { $0.id == profileID }) else { return }
        var lines = ["source,target"]
        for entry in profile.entries {
            lines.append("\(Self.csvEscape(entry.source)),\(Self.csvEscape(entry.target))")
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    public func formattedPrompt(forIDString idString: String, fallbackTranscribePath: String) -> String {
        guard let profile = activeProfile(idString: idString) else {
            return ""
        }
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

    private func load(seedTranscribeBasePath: String) {
        if let data = try? Data(contentsOf: storeURL),
           let decoded = try? JSONDecoder().decode(GlossaryDiskPayload.self, from: data),
           !decoded.profiles.isEmpty {
            profiles = decoded.profiles
            return
        }

        var seeded: [GlossaryProfile] = []
        let legacyTerms = LocalModelScanner.loadTermsPrompt(transcribeBasePath: seedTranscribeBasePath)
        if !legacyTerms.isEmpty {
            let tokens = legacyTerms
                .split(separator: " ")
                .map(String.init)
                .filter { !$0.isEmpty }
            let entries = tokens.prefix(40).map { GlossaryEntry(source: $0, target: "") }
            seeded.append(GlossaryProfile(name: "默认专业术语 (terms.txt)", entries: entries))
        } else {
            seeded.append(GlossaryProfile(name: "默认专业术语", entries: []))
        }
        seeded.append(GlossaryProfile(name: "漫画角色与专有名词", entries: []))
        profiles = seeded
        save()
    }

    public func mergeImportedProfiles(_ imported: [GlossaryProfile]) -> Int {
        guard !imported.isEmpty else { return 0 }
        var addedOrUpdated = 0
        for profile in imported {
            if let existingIdx = profiles.firstIndex(where: { $0.id == profile.id || $0.name.caseInsensitiveCompare(profile.name) == .orderedSame }) {
                for entry in profile.entries {
                    let cleanSrc = entry.source.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanTgt = entry.target.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanSrc.isEmpty else { continue }
                    if let eIdx = profiles[existingIdx].entries.firstIndex(where: { $0.source.caseInsensitiveCompare(cleanSrc) == .orderedSame }) {
                        profiles[existingIdx].entries[eIdx].target = cleanTgt
                    } else {
                        profiles[existingIdx].entries.append(GlossaryEntry(source: cleanSrc, target: cleanTgt))
                    }
                }
                addedOrUpdated += 1
            } else {
                profiles.append(profile)
                addedOrUpdated += 1
            }
        }
        if addedOrUpdated > 0 {
            save()
        }
        return addedOrUpdated
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(GlossaryDiskPayload(profiles: profiles))
            try data.write(to: storeURL, options: .atomic)
        } catch {
            // Non-fatal persistence failure
        }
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
