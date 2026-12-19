import Foundation

// MARK: - Post-edit feedback loop
//
// The user fixes one mistake in a transcript ("温凯街" → "温开杰"). We turn that single edit into
// a (wrong, right) pair, look for every other spelling in the whole transcript that sounds or looks
// like the right term ("文凯杰", "闻开届"), let the user tick which ones to replace, and remember the
// wrong spellings in the domain lexicon so the next transcript is fixed automatically.

/// One correction the user made: what was there, what it should be.
public struct SubtitleEditPair: Equatable, Hashable, Sendable {
    public var wrong: String
    public var right: String

    public init(wrong: String, right: String) {
        self.wrong = wrong
        self.right = right
    }
}

public enum SubtitleEditDiff {
    /// Smallest changed span between two versions of one cue, widened to something worth searching for:
    /// whole words for Latin text; for Chinese at least 2 characters (a one-character fix) or 3 (a name-sized fix),
    /// borrowing unchanged neighbours on the left first, since ASR usually gets the surname right.
    public static func pair(old: String, new: String) -> SubtitleEditPair? {
        let a = Array(old)
        let b = Array(new)
        guard a != b else { return nil }

        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
            suffix += 1
        }

        var lo = prefix
        var aHi = a.count - suffix
        var bHi = b.count - suffix

        let changed = Array(a[lo..<aHi]) + Array(b[lo..<bHi])
        if changed.contains(where: isLatinWordChar) {
            while lo > 0, isLatinWordChar(a[lo - 1]) { lo -= 1 }
            while aHi < a.count, bHi < b.count, isLatinWordChar(a[aHi]) { aHi += 1; bHi += 1 }
        } else if changed.contains(where: isHan) {
            let goal = max(aHi - lo, bHi - lo) >= 2 ? 3 : 2
            // Grow to a word-sized span, preferring neighbours that are not function characters
            // (我是文凯杰 → 温开杰 should give 文凯杰, not 是文凯).
            while bHi - lo < goal {
                let canLeft = lo > 0 && isHan(a[lo - 1])
                let canRight = aHi < a.count && bHi < b.count && isHan(a[aHi])
                let leftIsFunction = canLeft && functionChars.contains(a[lo - 1])
                let rightIsFunction = canRight && functionChars.contains(a[aHi])
                if canLeft && (!leftIsFunction || !canRight || rightIsFunction) {
                    lo -= 1
                } else if canRight {
                    aHi += 1
                    bHi += 1
                } else {
                    break
                }
            }
        }

        let wrong = String(a[lo..<aHi]).trimmingCharacters(in: .whitespacesAndNewlines)
        let right = String(b[lo..<bHi]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wrong.isEmpty, !right.isEmpty, wrong != right, right.count <= 40 else { return nil }
        return SubtitleEditPair(wrong: wrong, right: right)
    }

    /// Characters that rarely belong to a name or term (particles, pronouns, common verbs).
    static let functionChars: Set<Character> = Set("的了是在和就也都把被给对从我你他她它们这那说有个不一吗呢吧啊")

    static func isHan(_ ch: Character) -> Bool {
        guard ch.unicodeScalars.count == 1, let s = ch.unicodeScalars.first else { return false }
        return (0x4E00...0x9FFF).contains(s.value) || (0x3400...0x4DBF).contains(s.value)
    }

    static func isLatinWordChar(_ ch: Character) -> Bool {
        guard ch.isASCII else { return false }
        return ch.isLetter || ch.isNumber || ch == "_" || ch == "-" || ch == "'"
    }
}

/// A place in the transcript that probably has the same mistake.
public struct SubtitleFixCandidate: Identifiable, Equatable, Hashable, Sendable {
    public enum Match: String, Sendable {
        /// The exact wrong spelling the user just fixed.
        case exact
        /// Same pinyin (fuzzy zh/z, ch/c, sh/s, -ng) or a one-letter Latin slip: ticked by default.
        case phonetic
        /// Close but not the same sound: shown unticked so the user decides.
        case similar
    }

    public var id: String { "\(cueIndex):\(offset)" }
    public let cueIndex: Int
    /// Character offset inside the cue text.
    public let offset: Int
    public let length: Int
    public let original: String
    public let replacement: String
    public let match: Match

    public var checkedByDefault: Bool { match != .similar }

    public init(cueIndex: Int, offset: Int, length: Int, original: String, replacement: String, match: Match) {
        self.cueIndex = cueIndex
        self.offset = offset
        self.length = length
        self.original = original
        self.replacement = replacement
        self.match = match
    }
}

public enum SubtitleSimilarFinder {
    /// Every spot in `cues` that looks like a misspelling of `pair.right`.
    public static func find(_ pair: SubtitleEditPair, in cues: [SubtitleCue]) -> [SubtitleFixCandidate] {
        let right = pair.right
        guard !right.isEmpty else { return [] }
        if right.contains(where: SubtitleEditDiff.isHan) {
            return findHan(pair, in: cues)
        }
        return findLatin(pair, in: cues)
    }

    /// Applies the given candidates; offsets refer to the cues they were found in.
    public static func apply(_ candidates: [SubtitleFixCandidate], to cues: [SubtitleCue]) -> [SubtitleCue] {
        var out = cues
        let byCue = Dictionary(grouping: candidates, by: \.cueIndex)
        for (idx, list) in byCue where out.indices.contains(idx) {
            var chars = Array(out[idx].text)
            for c in list.sorted(by: { $0.offset > $1.offset }) {
                guard c.offset >= 0, c.offset + c.length <= chars.count,
                      String(chars[c.offset..<(c.offset + c.length)]) == c.original else { continue }
                chars.replaceSubrange(c.offset..<(c.offset + c.length), with: Array(c.replacement))
            }
            out[idx] = SubtitleCue(index: out[idx].index, timing: out[idx].timing, text: String(chars))
        }
        return out
    }

    // MARK: Chinese

    private static func findHan(_ pair: SubtitleEditPair, in cues: [SubtitleCue]) -> [SubtitleFixCandidate] {
        let right = Array(pair.right)
        let n = right.count
        let wrong = Array(pair.wrong)
        var pinyin: [Character: String] = [:]
        func syllable(_ ch: Character) -> String {
            if let s = pinyin[ch] { return s }
            let s = SubtitleEditDiff.isHan(ch)
                ? fuzzy(SubtitleTermProcessor.mandarinPinyinSyllables(String(ch)).first ?? String(ch))
                : String(ch).lowercased()
            pinyin[ch] = s
            return s
        }
        let rightSyl = right.map(syllable)

        var results: [SubtitleFixCandidate] = []
        for (ci, cue) in cues.enumerated() {
            let chars = Array(cue.text)
            var taken = [Bool](repeating: false, count: chars.count)

            // 1. The exact wrong spelling, whatever its length.
            if !wrong.isEmpty, wrong.count <= chars.count {
                var i = 0
                while i + wrong.count <= chars.count {
                    if Array(chars[i..<(i + wrong.count)]) == wrong {
                        results.append(SubtitleFixCandidate(
                            cueIndex: ci, offset: i, length: wrong.count,
                            original: pair.wrong, replacement: pair.right, match: .exact
                        ))
                        for k in i..<(i + wrong.count) { taken[k] = true }
                        i += wrong.count
                    } else {
                        i += 1
                    }
                }
            }

            // 2. Same-length windows that sound like the right term.
            guard chars.count >= n else { continue }
            var i = 0
            while i + n <= chars.count {
                let window = Array(chars[i..<(i + n)])
                if taken[i..<(i + n)].contains(true) || window == right || !window.allSatisfy(SubtitleEditDiff.isHan) {
                    i += 1
                    continue
                }
                let syl = window.map(syllable)
                var mismatches = 0
                var closeMismatch = true
                for (x, y) in zip(syl, rightSyl) where x != y {
                    mismatches += 1
                    if levenshtein(Array(x), Array(y)) > 1 { closeMismatch = false }
                }
                let match: SubtitleFixCandidate.Match?
                if mismatches == 0 {
                    match = .phonetic
                } else if n >= 3, mismatches == 1, closeMismatch, syl.first == rightSyl.first {
                    match = .similar
                } else {
                    match = nil
                }
                if let match {
                    results.append(SubtitleFixCandidate(
                        cueIndex: ci, offset: i, length: n,
                        original: String(window), replacement: pair.right, match: match
                    ))
                    i += n
                } else {
                    i += 1
                }
            }
        }
        return results.sorted { ($0.cueIndex, $0.offset) < ($1.cueIndex, $1.offset) }
    }

    /// Mandarin sounds ASR confuses most: retroflex vs flat initials, n/l, front vs back nasals.
    static func fuzzy(_ s: String) -> String {
        var x = s
        if x.hasPrefix("zh") { x = "z" + x.dropFirst(2) }
        else if x.hasPrefix("ch") { x = "c" + x.dropFirst(2) }
        else if x.hasPrefix("sh") { x = "s" + x.dropFirst(2) }
        else if x.hasPrefix("n") { x = "l" + x.dropFirst(1) }
        if x.hasSuffix("ang") || x.hasSuffix("eng") || x.hasSuffix("ing") { x = String(x.dropLast()) }
        return x
    }

    // MARK: Latin

    private static func findLatin(_ pair: SubtitleEditPair, in cues: [SubtitleCue]) -> [SubtitleFixCandidate] {
        let rightWords = pair.right.split(separator: " ").map(String.init)
        let k = max(1, rightWords.count)
        let rightLower = pair.right.lowercased()
        let wrongLower = pair.wrong.lowercased()
        let maxDist = rightLower.count >= 8 ? 2 : 1

        var results: [SubtitleFixCandidate] = []
        for (ci, cue) in cues.enumerated() {
            let chars = Array(cue.text)
            // Word spans (start, end) in character offsets.
            var spans: [(Int, Int)] = []
            var i = 0
            while i < chars.count {
                if SubtitleEditDiff.isLatinWordChar(chars[i]) {
                    let s = i
                    while i < chars.count, SubtitleEditDiff.isLatinWordChar(chars[i]) { i += 1 }
                    spans.append((s, i))
                } else {
                    i += 1
                }
            }
            guard spans.count >= k else { continue }
            var w = 0
            while w + k <= spans.count {
                let start = spans[w].0
                let end = spans[w + k - 1].1
                let text = String(chars[start..<end])
                let lower = text.lowercased()
                var match: SubtitleFixCandidate.Match?
                if text == pair.right {
                    match = nil
                } else if lower == wrongLower {
                    match = .exact
                } else if lower == rightLower {
                    match = .phonetic // only the casing differs
                } else if lower.first == rightLower.first, abs(lower.count - rightLower.count) <= maxDist {
                    let d = levenshtein(Array(lower), Array(rightLower))
                    if d == 1 { match = .phonetic } else if d <= maxDist { match = .similar }
                }
                if let match {
                    results.append(SubtitleFixCandidate(
                        cueIndex: ci, offset: start, length: end - start,
                        original: text, replacement: pair.right, match: match
                    ))
                    w += k
                } else {
                    w += 1
                }
            }
        }
        return results
    }

    static func levenshtein<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}

// MARK: - Timing

public enum SubtitleTiming {
    /// Parses "00:01:02,500 --> 00:01:04,000" (SRT) or "01:02.500 --> 01:04.000" (VTT) into seconds.
    public static func parse(_ timing: String) -> (start: Double, end: Double)? {
        let parts = timing.components(separatedBy: "-->")
        guard parts.count == 2,
              let s = seconds(parts[0]),
              let e = seconds(parts[1].split(separator: " ").first.map(String.init) ?? parts[1]) else { return nil }
        return (s, max(s, e))
    }

    static func seconds(_ raw: String) -> Double? {
        let t = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let comps = t.split(separator: ":").map(String.init)
        guard (2...3).contains(comps.count) else { return nil }
        var total = 0.0
        for c in comps {
            guard let v = Double(c) else { return nil }
            total = total * 60 + v
        }
        return total
    }

    /// Short label for the editor list, e.g. "01:02".
    public static func label(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.down))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }
}

// MARK: - Editable document

/// A transcript being proofread, plus the sibling exports that must stay in sync when it is saved.
public struct SubtitleEditDocument: Equatable, Sendable {
    public var cues: [SubtitleCue]
    /// The file that was opened (.srt or .vtt).
    public let fileURL: URL
    /// Untranslated exports of the same transcript (.srt/.vtt/.txt/.ass with the same stem) rewritten on save.
    public let mirrorURLs: [URL]
    /// The audio/video the transcript came from, needed to re-recognise individual cues.
    public let mediaURL: URL?

    public init(cues: [SubtitleCue], fileURL: URL, mirrorURLs: [URL] = [], mediaURL: URL? = nil) {
        self.cues = cues
        self.fileURL = fileURL
        self.mirrorURLs = mirrorURLs
        self.mediaURL = mediaURL
    }

    public static func load(fileURL: URL, outputs: [URL] = [], mediaURL: URL? = nil) throws -> SubtitleEditDocument {
        let raw = try String(contentsOf: fileURL, encoding: .utf8)
        let cues = TranslationService.parseSubtitleCues(raw, fileExtension: fileURL.pathExtension)
        let stem = fileURL.deletingPathExtension().lastPathComponent
        let editable: Set<String> = ["srt", "vtt", "txt", "ass"]
        let mirrors = outputs.filter {
            $0.standardizedFileURL != fileURL.standardizedFileURL
                && $0.deletingPathExtension().lastPathComponent == stem
                && editable.contains($0.pathExtension.lowercased())
        }
        return SubtitleEditDocument(cues: cues, fileURL: fileURL, mirrorURLs: mirrors, mediaURL: mediaURL)
    }

    /// Writes the opened file and every mirror. Returns the files written.
    @discardableResult
    public func save() throws -> [URL] {
        var written: [URL] = []
        for url in [fileURL] + mirrorURLs {
            switch url.pathExtension.lowercased() {
            case "srt":
                try SubtitleTermProcessor.renderSRT(cues: cues).write(to: url, atomically: true, encoding: .utf8)
            case "vtt":
                try SubtitleTermProcessor.renderVTT(cues: cues).write(to: url, atomically: true, encoding: .utf8)
            case "txt":
                try SubtitleTermProcessor.renderTXT(cues: cues).write(to: url, atomically: true, encoding: .utf8)
            case "ass":
                try TranslationService.writeASSFile(cues: cues, translations: nil, to: url, mode: .none)
            default:
                continue
            }
            written.append(url)
        }
        return written
    }
}
