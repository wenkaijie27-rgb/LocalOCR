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
    /// Which layer put each front term there (parallel to `frontTerms`).
    public let frontTiers: [LexiconTier]
    /// Every selected entry that did not fit in front.
    public let rearEntries: [LexiconEntry]
    /// Budget used, in `spec.unit`.
    public let used: Int
    public let selectedCount: Int

    public var capacity: Int { spec.capacity }

    /// Budget used by each layer, in `spec.unit`.
    public var usageByTier: [LexiconTier: Int] {
        var out: [LexiconTier: Int] = [:]
        for (term, tier) in zip(frontTerms, frontTiers) {
            out[tier, default: 0] += LexiconAllocator.cost(term, unit: spec.unit)
        }
        return out
    }

    public func terms(in tier: LexiconTier) -> [String] {
        zip(frontTerms, frontTiers).filter { $0.1 == tier }.map(\.0)
    }
}

public enum LexiconAllocator {
    /// Priority score for the static ordering (design 3.1 step 4):
    /// `weight × log(1+freq) × personal-hit boost × recency`.
    public static func score(_ entry: LexiconEntry, stats: LexiconPersonalStats?, now: Date = Date()) -> Double {
        // Termness keeps everyday words (精神, 医院) of frequency lists from taking the scarce front slots.
        let base = max(0.05, entry.weight) * max(0.02, entry.termness) * log(2.0 + Double(max(0, entry.freq)))
        guard let stats else { return base }
        let boost = 1.0 + min(2.0, Double(stats.hits) * 0.25 + Double(stats.corrections) * 0.5)
        var recency = 1.0
        if let last = stats.lastHit {
            let days = max(0, now.timeIntervalSince(last) / 86_400)
            recency = 1.0 + exp(-days / 14.0)
        }
        return base * boost * recency
    }

    static func cost(_ term: String, unit: TermBudgetUnit) -> Int {
        switch unit {
        case .tokens, .tokensPerSegment: return LexiconTokenEstimator.tokens(term) + 1 // separator
        case .entries, .entriesPerSegment: return 1
        }
    }

    /// Front-slot allocation (design 3.1):
    /// 1. session terms (本次专属词, up to `sessionShare` of the budget) 2. pinned 3. context hits
    /// 4. scored rest; leftover room goes back to session terms that did not fit their share.
    public static func allocate(
        spec: TermInjectionSpec,
        selected: [LexiconEntry],
        sessionTerms: [String] = [],
        pinned: Set<String> = [],
        contextHitIDs: Set<String> = [],
        stats: [String: LexiconPersonalStats] = [:],
        sessionShare: Double = 0.4,
        tiers: Set<LexiconTier> = Set(LexiconTier.allCases),
        now: Date = Date()
    ) -> LexiconAllocation {
        let pinnedEntries = tiers.contains(.pinned) ? selected.filter { pinned.contains($0.id) } : []
        let hitEntries = tiers.contains(.contextHit) ? selected.filter { contextHitIDs.contains($0.id) && !pinned.contains($0.id) } : []
        let rest = !tiers.contains(.scored) ? [] : selected
            .filter { !pinned.contains($0.id) && !contextHitIDs.contains($0.id) }
            .map { ($0, score($0, stats: stats[$0.statsKey], now: now)) }
            .sorted { $0.1 > $1.1 }
            .map(\.0)

        var frontTerms: [String] = []
        var frontEntries: [LexiconEntry] = []
        var frontTiers: [LexiconTier] = []
        var frontIDs = Set<String>()
        var seenTerms = Set<String>()
        var used = 0

        func tryAdd(_ term: String, entry: LexiconEntry?, tier: LexiconTier, limit: Int) -> Bool {
            let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !seenTerms.contains(clean.lowercased()) else { return true }
            let c = cost(clean, unit: spec.unit)
            guard used + c <= limit else { return false }
            seenTerms.insert(clean.lowercased())
            used += c
            frontTerms.append(clean)
            frontTiers.append(tier)
            if let entry {
                frontEntries.append(entry)
                frontIDs.insert(entry.id)
            }
            return true
        }

        if spec.capacity > 0 {
            let tokenBudget = spec.unit == .tokens || spec.unit == .tokensPerSegment
            let share = min(1, max(0.05, sessionShare))
            let sessionLimit = max(1, Int((Double(spec.capacity) * share).rounded(.down)))
            if tiers.contains(.session) {
                for term in sessionTerms { _ = tryAdd(term, entry: nil, tier: .session, limit: sessionLimit) }
            }
            outer: for (tier, entries) in [(LexiconTier.pinned, pinnedEntries), (.contextHit, hitEntries), (.scored, rest)] {
                for entry in entries where !tryAdd(entry.term, entry: entry, tier: tier, limit: spec.capacity) {
                    // A long term may not fit while shorter later ones still could; keep scanning
                    // only for per-entry budgets, stop at the first overflow for token budgets.
                    if tokenBudget, used >= spec.capacity - 1 { break outer }
                }
            }
            if tiers.contains(.session) {
                for term in sessionTerms { _ = tryAdd(term, entry: nil, tier: .session, limit: spec.capacity) }
            }
            // Keep session terms first in the prompt even when some were added in the leftover pass.
            let order = frontTiers.indices.sorted { a, b in
                let sa = frontTiers[a] == .session ? 0 : 1
                let sb = frontTiers[b] == .session ? 0 : 1
                return sa == sb ? a < b : sa < sb
            }
            frontTerms = order.map { frontTerms[$0] }
            frontTiers = order.map { frontTiers[$0] }
        }

        return LexiconAllocation(
            spec: spec,
            frontTerms: frontTerms,
            frontEntries: frontEntries,
            frontTiers: frontTiers,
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
