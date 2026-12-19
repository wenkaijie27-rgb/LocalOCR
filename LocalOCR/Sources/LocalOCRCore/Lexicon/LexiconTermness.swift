import Foundation

/// How much a word is a *domain term* rather than an everyday word, 0…1.
///
/// Frequency lists such as THUOCL rank words by how often they appear in domain text, so their top
/// entries are everyday words (精神, 医院, 检查). Those waste the small prompt budgets of Whisper and
/// the VLMs. Termness compares a word against the 40,000 most frequent multi-character words of a
/// general Chinese dictionary (jieba, MIT): the more common a word is in general text, the lower its
/// score. Words absent from the list (and Latin-script terms) score 1.
public enum LexiconTermness {
    /// Default threshold: entries below it count as common words.
    public static let defaultThreshold = 0.35

    private static let ranks: [String: Int] = loadRanks()

    /// Ranks at or above `strongRank` are plain everyday words (score 0); words rarer than `weakRank`
    /// or missing from the list score 1; in between the score rises with log(rank).
    private static let strongRank = 1_500.0
    private static let weakRank = 30_000.0

    public static var isAvailable: Bool { !ranks.isEmpty }

    public static func score(_ term: String) -> Double {
        let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return 0 }
        guard clean.unicodeScalars.contains(where: LexiconTokenEstimator.isCJK) else { return 1 }
        guard let rank = ranks[clean] else {
            // A single CJK character is never a useful term on its own.
            return clean.count <= 1 ? 0 : 1
        }
        let r = Double(rank)
        if r <= strongRank { return 0 }
        if r >= weakRank { return 1 }
        return (log(r) - log(strongRank)) / (log(weakRank) - log(strongRank))
    }

    public static func isCommonWord(_ term: String, threshold: Double = defaultThreshold) -> Bool {
        score(term) < threshold
    }

    private static func loadRanks() -> [String: Int] {
        guard let url = resourceURL(), let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var out: [String: Int] = [:]
        out.reserveCapacity(40_000)
        var rank = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) where !line.hasPrefix("#") {
            rank += 1
            out[String(line)] = rank
        }
        return out
    }

    private static func resourceURL() -> URL? {
        if let url = Bundle.main.url(forResource: "common_words_zh", withExtension: "txt", subdirectory: "lexicon") {
            return url
        }
        // Development and tests: <package>/Resources/lexicon/common_words_zh.txt next to Sources/.
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<5 {
            let candidate = dir.appendingPathComponent("Resources/lexicon/common_words_zh.txt")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }
}
