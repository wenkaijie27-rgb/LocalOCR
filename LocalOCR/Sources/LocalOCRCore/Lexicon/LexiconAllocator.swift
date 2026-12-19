import Foundation

/// Rough token counts for prompt budgets. Whisper uses the GPT-2 byte-level BPE:
/// a CJK character costs ~1.5 tokens on average, Latin text ~1 token per 4 chars.
public enum LexiconTokenEstimator {
    public static func tokens(_ text: String) -> Int {
        var cjk = 0
        var other = 0
        for scalar in text.unicodeScalars {
            if isCJK(scalar) {
                cjk += 1
            } else if !CharacterSet.whitespacesAndNewlines.contains(scalar) {
                other += 1
            }
        }
        return Int((Double(cjk) * 1.5).rounded(.up)) + Int((Double(other) / 4.0).rounded(.up))
    }

    static func isCJK(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0x20000...0x2A6DF:
            return true
        default:
            return false
        }
    }
}

/// Result of splitting the selected lexicon into "front" (injected before inference)
/// and "rear" (post-inference correction pool, unlimited).
public struct LexiconAllocation: Sendable {
    public let spec: TermInjectionSpec
    /// Terms placed in front, in priority order.
    public let frontTerms: [String]
    public let frontEntries: [LexiconEntry]
    /// Every selected entry that did not fit in front.
    public let rearEntries: [LexiconEntry]
    /// Budget used, in `spec.unit`.
    public let used: Int
    public let selectedCount: Int

    public var capacity: Int { spec.capacity }
}

public enum LexiconAllocator {
    /// Priority score for the static ordering (design 3.1 step 4):
    /// `weight × log(1+freq) × personal-hit boost × recency`.
    public static func score(_ entry: LexiconEntry, stats: LexiconPersonalStats?, now: Date = Date()) -> Double {
        let base = max(0.05, entry.weight) * log(2.0 + Double(max(0, entry.freq)))
        guard let stats else { return base }
        let boost = 1.0 + min(2.0, Double(stats.hits) * 0.25 + Double(stats.corrections) * 0.5)
        var recency = 1.0
        if let last = stats.lastHit {
            let days = max(0, now.timeIntervalSince(last) / 86_400)
            recency = 1.0 + exp(-days / 14.0)
        }
        return base * boost * recency
    }

    /// Front-slot allocation (design 3.1):
    /// 1. session terms (字幕「本次专属」) 2. pinned 3. context hits 4. scored rest; fill to capacity.
    public static func allocate(
        spec: TermInjectionSpec,
        selected: [LexiconEntry],
        sessionTerms: [String] = [],
        pinned: Set<String> = [],
        contextHitIDs: Set<String> = [],
        stats: [String: LexiconPersonalStats] = [:],
        now: Date = Date()
    ) -> LexiconAllocation {
        let pinnedEntries = selected.filter { pinned.contains($0.id) }
        let hitEntries = selected.filter { contextHitIDs.contains($0.id) && !pinned.contains($0.id) }
        let rest = selected
            .filter { !pinned.contains($0.id) && !contextHitIDs.contains($0.id) }
            .map { ($0, score($0, stats: stats[$0.statsKey], now: now)) }
            .sorted { $0.1 > $1.1 }
            .map(\.0)

        var frontTerms: [String] = []
        var frontEntries: [LexiconEntry] = []
        var frontIDs = Set<String>()
        var seenTerms = Set<String>()
        var used = 0

        func cost(_ term: String) -> Int {
            switch spec.unit {
            case .tokens, .tokensPerSegment: return LexiconTokenEstimator.tokens(term) + 1 // separator
            case .entries, .entriesPerSegment: return 1
            }
        }

        func tryAdd(_ term: String, entry: LexiconEntry?) -> Bool {
            let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, seenTerms.insert(clean.lowercased()).inserted else { return true }
            let c = cost(clean)
            guard used + c <= spec.capacity else { return false }
            used += c
            frontTerms.append(clean)
            if let entry {
                frontEntries.append(entry)
                frontIDs.insert(entry.id)
            }
            return true
        }

        if spec.capacity > 0 {
            // Session terms always go first; they are never truncated by lower tiers.
            for term in sessionTerms { _ = tryAdd(term, entry: nil) }
            outer: for tier in [pinnedEntries, hitEntries, rest] {
                for entry in tier where !tryAdd(entry.term, entry: entry) {
                    // A long term may not fit while shorter later ones still could; keep scanning
                    // only for per-entry budgets, stop at the first overflow for token budgets.
                    if spec.unit == .tokens || spec.unit == .tokensPerSegment {
                        if used >= spec.capacity - 1 { break outer }
                    }
                }
            }
        }

        return LexiconAllocation(
            spec: spec,
            frontTerms: frontTerms,
            frontEntries: frontEntries,
            rearEntries: selected.filter { !frontIDs.contains($0.id) },
            used: used,
            selectedCount: selected.count
        )
    }

    /// Whisper lead sentence built from front terms, within the token budget.
    public static func whisperPrompt(terms: [String], language: SubtitleLanguage, budget: Int = 180) -> String {
        guard !terms.isEmpty else { return "" }
        let containsCJK = terms.prefix(12).contains { $0.unicodeScalars.contains(where: LexiconTokenEstimator.isCJK) }
        let zh = (language == .zh || language == .auto) && containsCJK
        let lead = zh ? "以下内容包含专有名词与人名：" : "Proper nouns and terms: "
        let sep = zh ? "，" : ", "
        var used = LexiconTokenEstimator.tokens(lead)
        var picked: [String] = []
        for term in terms {
            let c = LexiconTokenEstimator.tokens(term) + 1
            if used + c > budget + LexiconTokenEstimator.tokens(lead) { break }
            used += c
            picked.append(term)
        }
        guard !picked.isEmpty else { return "" }
        return lead + picked.joined(separator: sep) + (zh ? "。" : ".")
    }
}
