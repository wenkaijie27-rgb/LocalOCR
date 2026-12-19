import Foundation

/// Post-inference "candidate + gate" correction (design 4.2).
///
/// Gate rules (from the 2026 OCR post-correction findings — free LLM rewriting "fixes" correct text):
/// 1. A candidate may only turn text into a lexicon canonical form, never free text.
/// 2. High confidence (known variant, or a pure visual-confusion match) is replaced directly.
/// 3. Medium confidence (edit distance 1, not explained by a confusion pair) is only flagged.
public enum LexiconCorrectionConfidence: String, Sendable {
    case high
    case medium
}

public struct LexiconCorrection: Hashable, Sendable {
    public let original: String
    public let replacement: String
    public let entryID: String
    public let confidence: LexiconCorrectionConfidence
}

public struct LexiconCorrectionResult: Sendable {
    public let text: String
    public let applied: [LexiconCorrection]
    public let suspects: [LexiconCorrection]
}

/// OCR similarity: glyph confusion table + edit distance 1.
public final class LexiconGlyphCorrector: @unchecked Sendable {
    private let entries: [LexiconEntry]
    private let variantMatcher: LexiconMatcher
    /// skeleton → entry indices
    private var skeletonIndex: [String: [Int]] = [:]
    /// symmetric-delete keys (distance 1) for longer Latin terms → entry indices
    private var deleteIndex: [String: [Int]] = [:]
    private var windowLengths: Set<Int> = []
    private let exactTerms: Set<String>
    /// `original→replacement` pairs the user told the app never to apply again.
    private let blocked: Set<String>

    public static func blockKey(_ original: String, _ replacement: String) -> String { original + "→" + replacement }

    /// Multi-character shape confusions, applied before single-character ones.
    private static let multiConfusions: [(String, String)] = [
        ("rn", "m"), ("vv", "w"), ("cl", "d"), ("ii", "u"),
    ]
    /// Single-character shape confusions → representative.
    private static let charConfusions: [Character: Character] = [
        "0": "o", "1": "l", "i": "l", "|": "l", "!": "l", "5": "s", "8": "b", "6": "b", "2": "z", "9": "g",
        "已": "己", "巳": "己", "末": "未", "士": "土", "曰": "日", "戌": "戊", "戍": "戊", "入": "人",
        "夭": "天", "干": "千", "于": "千", "毋": "母", "冶": "治", "汨": "汩", "免": "兔", "侯": "候",
        "ー": "一", "－": "-", "—": "-", "，": ",", "。": ".",
    ]

    public init(entries: [LexiconEntry], learnedVariants: [String: [String]] = [:], blocked: Set<String> = []) {
        self.blocked = blocked
        var enriched = entries
        for i in enriched.indices {
            if let extra = learnedVariants[enriched[i].statsKey], !extra.isEmpty {
                enriched[i].variants.append(contentsOf: extra.filter { !enriched[i].variants.contains($0) })
            }
        }
        self.entries = enriched
        self.variantMatcher = LexiconMatcher(entries: enriched.filter { !$0.variants.isEmpty }, includeVariants: true)
        self.exactTerms = Set(enriched.map { $0.term.lowercased() })
        for (idx, entry) in enriched.enumerated() {
            let term = entry.term
            let isCJK = term.unicodeScalars.contains(where: LexiconTokenEstimator.isCJK)
            guard term.count >= (isCJK ? 2 : 4) else { continue }
            let sk = Self.skeleton(term)
            skeletonIndex[sk, default: []].append(idx)
            // rn→m style confusions change the surface length by one either way.
            for len in [term.count - 1, term.count, term.count + 1] where len >= 2 && len <= 32 {
                windowLengths.insert(len)
            }
            if !isCJK && term.count >= 6 {
                for key in Self.deletes(term.lowercased()) {
                    deleteIndex[key, default: []].append(idx)
                }
            }
        }
    }

    public var isEmpty: Bool { entries.isEmpty }

    public func correct(_ text: String) -> LexiconCorrectionResult {
        guard !entries.isEmpty, !text.isEmpty else {
            return LexiconCorrectionResult(text: text, applied: [], suspects: [])
        }
        var applied: [LexiconCorrection] = []
        var suspects: [LexiconCorrection] = []

        // 1. Known variants → canonical (high confidence).
        var current = text
        let variantHits = variantMatcher.hits(in: current).filter(\.isVariant)
        if !variantHits.isEmpty {
            var chars = Array(current)
            for hit in variantHits.reversed() {
                let entry = variantMatcher.entries[hit.entryIndex]
                let original = String(chars[hit.start..<(hit.start + hit.length)])
                if blocked.contains(Self.blockKey(original, entry.term)) { continue }
                chars.replaceSubrange(hit.start..<(hit.start + hit.length), with: Array(entry.term))
                applied.append(LexiconCorrection(original: original, replacement: entry.term, entryID: entry.id, confidence: .high))
            }
            current = String(chars)
        }

        // 2. Glyph-skeleton windows.
        var chars = Array(current)
        var i = 0
        var replacements: [(start: Int, length: Int, term: String, correction: LexiconCorrection)] = []
        let lengths = windowLengths.sorted(by: >)
        while i < chars.count {
            var advanced = false
            for len in lengths where i + len <= chars.count {
                let window = Array(chars[i..<(i + len)])
                let windowStr = String(window)
                let isCJK = windowStr.unicodeScalars.contains(where: LexiconTokenEstimator.isCJK)
                if !isCJK && !Self.onWordBoundary(chars, start: i, length: len) { continue }
                if exactTerms.contains(windowStr.lowercased()) { continue }

                if let candidates = skeletonIndex[Self.skeleton(windowStr)], let idx = candidates.first {
                    let entry = entries[idx]
                    guard entry.term.lowercased() != windowStr.lowercased() else { continue }
                    if blocked.contains(Self.blockKey(windowStr, entry.term)) { continue }
                    let ambiguous = Set(candidates.map { entries[$0].term }).count > 1
                    // Short CJK (2 chars) and ambiguous skeletons are flagged, never auto-replaced.
                    let shortCJK = isCJK && entry.term.count < 3
                    let c = LexiconCorrection(
                        original: windowStr,
                        replacement: entry.term,
                        entryID: entry.id,
                        confidence: (ambiguous || shortCJK) ? .medium : .high
                    )
                    if c.confidence == .high {
                        replacements.append((i, len, entry.term, c))
                        i += len
                        advanced = true
                        break
                    } else {
                        suspects.append(c)
                    }
                } else if !isCJK && len >= 6, let entry = deleteNeighbor(windowStr.lowercased()) {
                    suspects.append(LexiconCorrection(original: windowStr, replacement: entry.term, entryID: entry.id, confidence: .medium))
                }
            }
            if !advanced { i += 1 }
        }
        for r in replacements.reversed() {
            chars.replaceSubrange(r.start..<(r.start + r.length), with: Array(r.term))
            applied.append(r.correction)
        }
        return LexiconCorrectionResult(text: String(chars), applied: applied, suspects: Self.dedup(suspects))
    }

    /// Dual-engine reconciliation (design 2.2-B2): terms the reference engine (Vision) read exactly
    /// but the primary engine (VLM) did not are cross-engine evidence, so their medium
    /// matches in the primary text are promoted to replacements.
    public func reconcile(primary: String, reference: String) -> LexiconCorrectionResult {
        let base = correct(primary)
        let refMatcher = LexiconMatcher(entries: entries, includeVariants: false)
        let refTerms = Set(refMatcher.matchedEntries(in: reference).map(\.term))
        guard !refTerms.isEmpty else { return base }
        var text = base.text
        var applied = base.applied
        var remaining: [LexiconCorrection] = []
        for s in base.suspects {
            if refTerms.contains(s.replacement), !text.contains(s.replacement), let r = text.range(of: s.original) {
                text.replaceSubrange(r, with: s.replacement)
                applied.append(LexiconCorrection(original: s.original, replacement: s.replacement, entryID: s.entryID, confidence: .high))
            } else {
                remaining.append(s)
            }
        }
        return LexiconCorrectionResult(text: text, applied: applied, suspects: remaining)
    }

    private func deleteNeighbor(_ window: String) -> LexiconEntry? {
        var found: Set<Int> = []
        for key in Self.deletes(window) + [window] {
            if let idxs = deleteIndex[key] { found.formUnion(idxs) }
        }
        let terms = Set(found.map { entries[$0].term })
        guard terms.count == 1, let idx = found.first else { return nil }
        return entries[idx]
    }

    static func skeleton(_ raw: String) -> String {
        var s = raw.lowercased()
        for (from, to) in multiConfusions {
            s = s.replacingOccurrences(of: from, with: to)
        }
        return String(s.map { charConfusions[$0] ?? $0 })
    }

    static func deletes(_ s: String) -> [String] {
        let chars = Array(s)
        guard chars.count > 1 else { return [] }
        return chars.indices.map { idx in
            var copy = chars
            copy.remove(at: idx)
            return String(copy)
        }
    }

    private static func onWordBoundary(_ chars: [Character], start: Int, length: Int) -> Bool {
        if start > 0, LexiconMatcher.isWordChar(chars[start - 1]) { return false }
        let end = start + length
        if end < chars.count, LexiconMatcher.isWordChar(chars[end]) { return false }
        return true
    }

    private static func dedup(_ items: [LexiconCorrection]) -> [LexiconCorrection] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.original + "→" + $0.replacement).inserted }
    }
}

/// Translation similarity: term compliance (design 2.3-B).
public enum LexiconCompliance {
    /// Entries hit in `source` whose required target is missing from `translation`.
    public static func missingTerms(source: String, translation: String, matcher: LexiconMatcher, targetLang: String) -> [LexiconEntry] {
        let lowOut = translation.lowercased()
        return matcher.matchedEntries(in: source).filter { entry in
            guard let target = entry.target(for: targetLang), !target.isEmpty else { return false }
            return !lowOut.contains(target.lowercased())
        }
    }

    /// Pre-substitution: write the required target straight into the source so any engine
    /// (including Google / Microsoft, which take no prompt) carries it through verbatim.
    public static func presubstitute(_ source: String, matcher: LexiconMatcher, targetLang: String) -> String {
        let hits = matcher.hits(in: source)
        guard !hits.isEmpty else { return source }
        var chars = Array(source)
        for hit in hits.reversed() {
            let entry = matcher.entries[hit.entryIndex]
            guard let target = entry.target(for: targetLang), !target.isEmpty else { continue }
            chars.replaceSubrange(hit.start..<(hit.start + hit.length), with: Array(target))
        }
        return String(chars)
    }

    /// Glossary lines for an LLM prompt: only the entries this segment actually mentions.
    public static func promptLines(for entries: [LexiconEntry], targetLang: String, tokenBudget: Int = 400) -> [String] {
        var used = 0
        var lines: [String] = []
        for entry in entries {
            let line: String
            if entry.doNotTranslate {
                line = "\(entry.term) → \(entry.term) (keep as-is)"
            } else if let target = entry.target(for: targetLang) {
                line = "\(entry.term) → \(target)"
            } else {
                continue
            }
            let c = LexiconTokenEstimator.tokens(line) + 1
            guard used + c <= tokenBudget else { break }
            used += c
            lines.append(line)
        }
        return lines
    }
}
