import Foundation

/// One occurrence of a lexicon pattern in a text.
public struct LexiconHit: Hashable, Sendable {
    /// Index into the matcher's `entries`.
    public let entryIndex: Int
    /// The matched surface form (canonical term or a variant).
    public let matched: String
    /// Character offsets in the searched text.
    public let start: Int
    public let length: Int
    public let isVariant: Bool
}

/// Aho-Corasick multi-pattern matcher over canonical terms (and optionally variants).
/// Tens of thousands of patterns, millisecond lookups; ASCII is matched case-insensitively
/// and only on word boundaries, CJK is matched anywhere.
public final class LexiconMatcher: @unchecked Sendable {
    private struct Node {
        var next: [Character: Int] = [:]
        var fail: Int = 0
        /// (pattern index) emitted at this node, including via dictionary suffix links.
        var outputs: [Int] = []
    }

    private struct Pattern {
        let entryIndex: Int
        let surface: String
        let length: Int
        let isVariant: Bool
        let needsWordBoundary: Bool
    }

    public let entries: [LexiconEntry]
    private var nodes: [Node] = [Node()]
    private var patterns: [Pattern] = []

    public init(entries: [LexiconEntry], includeVariants: Bool = true, minLength: Int = 2) {
        self.entries = entries
        for (idx, entry) in entries.enumerated() {
            add(entry.term, entryIndex: idx, isVariant: false, minLength: minLength)
            if includeVariants {
                for variant in entry.variants where variant != entry.term {
                    add(variant, entryIndex: idx, isVariant: true, minLength: minLength)
                }
            }
        }
        buildFailureLinks()
    }

    public var isEmpty: Bool { patterns.isEmpty }

    private func add(_ raw: String, entryIndex: Int, isVariant: Bool, minLength: Int) {
        let surface = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(surface.lowercased())
        guard chars.count >= minLength else { return }
        var state = 0
        for ch in chars {
            if let nxt = nodes[state].next[ch] {
                state = nxt
            } else {
                nodes.append(Node())
                let created = nodes.count - 1
                nodes[state].next[ch] = created
                state = created
            }
        }
        let first = chars.first!, last = chars.last!
        patterns.append(Pattern(
            entryIndex: entryIndex,
            surface: surface,
            length: chars.count,
            isVariant: isVariant,
            needsWordBoundary: Self.isWordChar(first) || Self.isWordChar(last)
        ))
        nodes[state].outputs.append(patterns.count - 1)
    }

    private func buildFailureLinks() {
        var queue: [Int] = []
        for (_, child) in nodes[0].next {
            nodes[child].fail = 0
            queue.append(child)
        }
        var head = 0
        while head < queue.count {
            let state = queue[head]
            head += 1
            for (ch, child) in nodes[state].next {
                queue.append(child)
                var f = nodes[state].fail
                while f != 0 && nodes[f].next[ch] == nil {
                    f = nodes[f].fail
                }
                let target = nodes[f].next[ch].flatMap { $0 == child ? nil : $0 } ?? 0
                nodes[child].fail = target
                nodes[child].outputs.append(contentsOf: nodes[target].outputs)
            }
        }
    }

    /// All hits, leftmost-longest and non-overlapping.
    public func hits(in text: String) -> [LexiconHit] {
        guard !patterns.isEmpty, !text.isEmpty else { return [] }
        let chars = Array(text.lowercased())
        var raw: [LexiconHit] = []
        var state = 0
        for (i, ch) in chars.enumerated() {
            while state != 0 && nodes[state].next[ch] == nil {
                state = nodes[state].fail
            }
            state = nodes[state].next[ch] ?? 0
            for pIdx in nodes[state].outputs {
                let p = patterns[pIdx]
                let start = i - p.length + 1
                if p.needsWordBoundary {
                    if start > 0, Self.isWordChar(chars[start - 1]) { continue }
                    if i + 1 < chars.count, Self.isWordChar(chars[i + 1]) { continue }
                }
                raw.append(LexiconHit(entryIndex: p.entryIndex, matched: p.surface, start: start, length: p.length, isVariant: p.isVariant))
            }
        }
        // Leftmost-longest, canonical over variant on ties.
        raw.sort {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.length != $1.length { return $0.length > $1.length }
            return !$0.isVariant && $1.isVariant
        }
        var result: [LexiconHit] = []
        var cursor = 0
        for hit in raw where hit.start >= cursor {
            result.append(hit)
            cursor = hit.start + hit.length
        }
        return result
    }

    /// Distinct entries mentioned in the text, in first-occurrence order.
    public func matchedEntries(in text: String) -> [LexiconEntry] {
        var seen = Set<Int>()
        return hits(in: text).compactMap { seen.insert($0.entryIndex).inserted ? entries[$0.entryIndex] : nil }
    }

    static func isWordChar(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        return scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_")
    }
}
