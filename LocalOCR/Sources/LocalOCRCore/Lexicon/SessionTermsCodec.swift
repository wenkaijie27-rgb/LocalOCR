import Foundation

/// One item of 「这次用的词」: either a plain term or a correction pair (heard as → write as).
public enum SessionTermItem: Hashable, Sendable {
    case term(String)
    case correction(wrong: String, right: String)

    public var canonical: String {
        switch self {
        case .term(let t): t
        case .correction(_, let right): right
        }
    }
}

/// Reads and writes the session-term text (`AppSettings.subtitleCustomHotwords`).
///
/// Reading is forgiving so nobody has to know the "right" punctuation:
/// - separators: new line, `,` `，` `;` `；` `、` `|` `｜` tab, and `/` `／` between plain terms;
/// - a space splits only next to a CJK character (「小温 温开杰」 → 2 words, 「Apple Intelligence」 stays one);
/// - correction arrows: `=>` `＝＞` `->` `→` `⇒` `=` …; only the word right before the arrow is
///   the wrong spelling (「小温/温凯街=>温开杰」 = term 小温 + correction 温凯街 → 温开杰);
/// - the old help text's example 「错=>对」 typed in literally is ignored.
/// Writing is canonical: one item per line, corrections as `wrong=>right`.
public enum SessionTermsCodec {
    static let hardSeparators: Set<Character> = ["\n", "\r", ",", "，", ";", "；", "、", "|", "｜", "\t"]
    static let slashes: Set<Character> = ["/", "／"]
    static let arrows = ["=>", "＝＞", "＝>", "=＞", "->", "－＞", "－>", "→", "⇒", "➜", "⟶", "=", "＝"]

    public static func parse(_ raw: String) -> [SessionTermItem] {
        var items: [SessionTermItem] = []
        var seen = Set<String>()
        func add(_ item: SessionTermItem) {
            let key: String
            switch item {
            case .term(let t): key = "t:" + t.lowercased()
            case .correction(let w, let r): key = "c:" + w.lowercased() + "→" + r.lowercased()
            }
            if seen.insert(key).inserted { items.append(item) }
        }

        let pieceSeparators: Set<Character> = ["\n", "\r", ",", "，", ";", "；", "|", "｜", "\t"]
        for piece in raw.split(whereSeparator: { pieceSeparators.contains($0) }).map(String.init) {
            if let arrow = firstArrow(in: piece) {
                // Only the word right before the arrow is the wrong spelling: in
                // 「小温/温开杰/温凯街=>温开杰」 the earlier pieces are ordinary terms.
                let right = clean(String(piece[arrow.upperBound...]))
                let left = String(piece[..<arrow.lowerBound])
                var leftPieces = splitPlain(left)
                let wrong = leftPieces.popLast() ?? ""
                for term in leftPieces { add(.term(term)) }
                guard !right.isEmpty else { continue }
                if isPlaceholder(wrong: wrong, right: right) { continue }
                if wrong.isEmpty || wrong == right {
                    add(.term(right))
                } else {
                    add(.correction(wrong: wrong, right: right))
                }
            } else {
                for term in splitPlain(piece) { add(.term(term)) }
            }
        }
        return items
    }

    public static func serialize(_ items: [SessionTermItem]) -> String {
        items.map { item in
            switch item {
            case .term(let t): t
            case .correction(let w, let r): "\(w)=>\(r)"
            }
        }
        .joined(separator: "\n")
    }

    /// Terms that go to the models, in order, without duplicates.
    public static func canonicalTerms(_ raw: String) -> [String] {
        var seen = Set<String>()
        return parse(raw).map(\.canonical).filter { seen.insert($0.lowercased()).inserted }
    }

    /// Whether `text` contains a separator, i.e. what was typed so far should become chips.
    public static func containsSeparator(_ text: String) -> Bool {
        if text.contains(where: { hardSeparators.contains($0) }) { return true }
        if firstArrow(in: text) == nil, text.contains(where: { slashes.contains($0) }) { return true }
        return splitPlain(text).count > 1
    }

    // MARK: - Internals

    /// The example from the old help text, typed in literally (「错=>对」, "wrong=>right").
    static func isPlaceholder(wrong: String, right: String) -> Bool {
        let pairs: Set<String> = ["错→对", "wrong→right", "错误→正确", "错词→正词"]
        return pairs.contains(wrong.lowercased() + "→" + right.lowercased())
    }

    static func clean(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”'‘’「」『』")))
    }

    static func firstArrow(in s: String) -> Range<String.Index>? {
        // Earliest arrow wins; at the same spot the longer one (`=>` over `=`).
        arrows.compactMap { s.range(of: $0) }.min { a, b in
            a.lowerBound == b.lowerBound ? s.distance(from: a.lowerBound, to: a.upperBound) > s.distance(from: b.lowerBound, to: b.upperBound) : a.lowerBound < b.lowerBound
        }
    }

    /// Splits a chunk without arrows on slashes and on spaces that touch a CJK character.
    static func splitPlain(_ chunk: String) -> [String] {
        var pieces: [String] = []
        for part in chunk.split(whereSeparator: { slashes.contains($0) || hardSeparators.contains($0) }) {
            let chars = Array(part)
            var current = ""
            for (i, ch) in chars.enumerated() {
                if ch.isWhitespace {
                    let prev = chars[..<i].last { !$0.isWhitespace }
                    let next = chars[(i + 1)...].first { !$0.isWhitespace }
                    if isCJK(prev) || isCJK(next) {
                        if !current.isEmpty { pieces.append(current) }
                        current = ""
                        continue
                    }
                }
                current.append(ch)
            }
            if !current.isEmpty { pieces.append(current) }
        }
        return pieces.map(clean).filter { !$0.isEmpty }
    }

    static func isCJK(_ ch: Character?) -> Bool {
        guard let ch, let scalar = ch.unicodeScalars.first else { return false }
        return LexiconTokenEstimator.isCJK(scalar)
    }
}
