import Foundation

// Who said each line of a transcript. The diarizer gives speaker turns; whisper gives word times; this file joins
// them: a speaker for every word, short replies the diarizer missed, clusters that are one person, and cues split
// where the speaker changes. Everything here is a pure function so it is tested without models.

/// One stretch of speech by one diarizer cluster.
public struct SpeakerTurn: Equatable, Sendable {
    public let speaker: String
    public let start: Double
    public let end: Double

    public init(speaker: String, start: Double, end: Double) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }
}

/// A word (or token) with its time, from whisper.
public struct TimedWord: Equatable, Sendable {
    public let text: String
    public let start: Double
    public let end: Double
    /// The first word of a whisper segment (whisper starts a segment at a pause or a sentence end).
    public let startsSegment: Bool

    public init(text: String, start: Double, end: Double, startsSegment: Bool = false) {
        self.text = text
        self.start = start
        self.end = max(start, end)
        self.startsSegment = startsSegment
    }

    public func with(text: String) -> TimedWord {
        TimedWord(text: text, start: start, end: end, startsSegment: startsSegment)
    }
}

/// Who said a word: a cluster id, or unsure (the evidence did not settle it).
public enum SpeakerTag: Equatable, Hashable, Sendable {
    case speaker(String)
    case uncertain
}

// MARK: - Word timings from whisper

public enum WhisperWordTimings {
    /// Words from whisper-cli's full JSON (`-ojf`). Special tokens are dropped. A Chinese character can be split
    /// over two tokens (each holding part of its UTF-8 bytes); such tokens are joined back into one word, with the
    /// text taken from the segment text, which is always whole.
    public static func words(fromJSON data: Data) -> [TimedWord] {
        // Partial UTF-8 sequences in token texts make the file invalid UTF-8; decode leniently (they become U+FFFD).
        let text = String(decoding: data, as: UTF8.self)
        guard let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let segments = root["transcription"] as? [[String: Any]] else { return [] }
        var words: [TimedWord] = []
        for segment in segments {
            let segmentText = (segment["text"] as? String) ?? ""
            let tokens = (segment["tokens"] as? [[String: Any]]) ?? []
            var joined = joinTokens(segmentText: segmentText, tokens: tokens.compactMap(token))
            if let offsets = segment["offsets"] as? [String: Any],
               let from = (offsets["from"] as? NSNumber)?.doubleValue, let to = (offsets["to"] as? NSNumber)?.doubleValue {
                joined = placeInSegment(joined, from: from / 1000, to: to / 1000)
            }
            words += joined.enumerated().map { $0.offset == 0 ? TimedWord(text: $0.element.text, start: $0.element.start, end: $0.element.end, startsSegment: true) : $0.element }
        }
        return words
    }

    /// With voice activity detection on, whisper-cli moves segment times back onto the recording but leaves token
    /// times on the shortened, speech-only timeline. Tokens that fall outside their segment are spread over it.
    static func placeInSegment(_ words: [TimedWord], from: Double, to: Double) -> [TimedWord] {
        guard let first = words.first?.start, let last = words.map(\.end).max(), to > from else { return words }
        let slack = 1.0
        if first >= from - slack && last <= to + slack { return words }
        let span = max(last - first, 0.001)
        let scale = (to - from) / span
        return words.map {
            TimedWord(text: $0.text, start: from + ($0.start - first) * scale, end: from + ($0.end - first) * scale, startsSegment: $0.startsSegment)
        }
    }

    static func token(_ raw: [String: Any]) -> (text: String, start: Double, end: Double)? {
        guard let text = raw["text"] as? String, let offsets = raw["offsets"] as? [String: Any],
              let from = (offsets["from"] as? NSNumber)?.doubleValue, let to = (offsets["to"] as? NSNumber)?.doubleValue else { return nil }
        if text.hasPrefix("[_") && text.hasSuffix("]") { return nil }
        return (text, from / 1000, to / 1000)
    }

    static func joinTokens(segmentText: String, tokens: [(text: String, start: Double, end: Double)]) -> [TimedWord] {
        var words: [TimedWord] = []
        var cursor = segmentText.startIndex
        var pending: [(start: Double, end: Double)] = []
        func flush(upTo end: String.Index) {
            guard let first = pending.first, let last = pending.last else { return }
            let piece = String(segmentText[cursor..<end]).replacingOccurrences(of: "\u{FFFD}", with: "")
            if !piece.isEmpty { words.append(TimedWord(text: piece, start: first.start, end: last.end)) }
            pending = []
        }
        for token in tokens {
            if token.text.contains("\u{FFFD}") {
                pending.append((token.start, token.end))
                continue
            }
            if !token.text.isEmpty, let range = segmentText.range(of: token.text, range: cursor..<segmentText.endIndex) {
                flush(upTo: range.lowerBound)
                cursor = range.upperBound
            } else {
                pending = []
            }
            words.append(TimedWord(text: token.text, start: token.start, end: token.end))
        }
        flush(upTo: segmentText.endIndex)
        return words.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

// MARK: - Speakers for words

public enum SpeakerAttribution {
    /// The cluster whose turns overlap the word most. A word in a short pause between turns (whisper's word times
    /// are often a few tenths of a second off) takes the nearest turn within `tolerance`; nil when none is that close.
    public static func assign(words: [TimedWord], turns: [SpeakerTurn], tolerance: Double = 0.25) -> [String?] {
        let sorted = turns.sorted { $0.start < $1.start }
        var first = 0
        return words.map { word in
            let start = word.end - word.start < 0.02 ? word.start - 0.05 : word.start
            let end = word.end - word.start < 0.02 ? word.end + 0.05 : word.end
            while first < sorted.count, sorted[first].end < start - 30 { first += 1 }
            var overlap: [String: Double] = [:]
            var nearest: (speaker: String, distance: Double)?
            var i = first
            while i < sorted.count, sorted[i].start < end + tolerance {
                let o = min(end, sorted[i].end) - max(start, sorted[i].start)
                if o > 0 {
                    overlap[sorted[i].speaker, default: 0] += o
                } else if -o <= tolerance, nearest == nil || -o < nearest!.distance {
                    nearest = (sorted[i].speaker, -o)
                }
                i += 1
            }
            return overlap.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key ?? nearest?.speaker
        }
    }

    /// A single short word of another speaker between two words of the same speaker is the boundary jitter of
    /// the diarizer, not a turn: it takes its neighbours' speaker.
    public static func smoothIslands(_ labels: [String?], words: [TimedWord], maxSeconds: Double = 0.35) -> [String?] {
        guard labels.count >= 3 else { return labels }
        var out = labels
        for i in 1..<(labels.count - 1) {
            guard let left = out[i - 1], let right = labels[i + 1], left == right,
                  let mine = labels[i], mine != left, words[i].end - words[i].start <= maxSeconds else { continue }
            out[i] = left
        }
        return out
    }

    /// A speaker changes where the voice pauses or a clause ends, not inside a phrase: each phrase (words with no
    /// pause of `minPause`, clause punctuation or whisper segment start between them) takes the speaker who says
    /// most of it. Unsure or
    /// unlabelled words keep their tag only when nobody in the phrase is known.
    public static func unifyPhrases(_ tags: [SpeakerTag?], words: [TimedWord], minPause: Double = 0.2) -> [SpeakerTag?] {
        guard tags.count == words.count, !tags.isEmpty else { return tags }
        let clauseEnd: Set<Character> = ["，", "。", "？", "！", "；", ",", ".", "?", "!", ";", "、"]
        var out = tags
        var start = 0
        func close(_ end: Int) {
            var votes: [String: Double] = [:]
            for i in start..<end {
                if case .speaker(let id)? = tags[i] { votes[id, default: 0] += max(0.05, words[i].end - words[i].start) }
            }
            if let winner = votes.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key {
                for i in start..<end { out[i] = .speaker(winner) }
            }
            start = end
        }
        for i in 1..<words.count {
            let pause = words[i].start - words[i - 1].end
            let punctuated = words[i - 1].text.last.map(clauseEnd.contains) ?? false
                || words[i].text.first.map(clauseEnd.contains) ?? false
            if pause >= minPause || punctuated || words[i].startsSegment { close(i) }
        }
        close(words.count)
        return out
    }

    /// Runs of words no turn covers, as index ranges.
    public static func gaps(in labels: [String?]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var start: Int?
        for (i, label) in labels.enumerated() {
            if label == nil {
                if start == nil { start = i }
            } else if let s = start {
                result.append(s..<i)
                start = nil
            }
        }
        if let s = start { result.append(s..<labels.count) }
        return result
    }

    /// A gap glued to the same speaker's words on both sides (no pause longer than `maxPause`) is that speaker going
    /// on, not someone else replying.
    public static func isContinuation(_ gap: Range<Int>, labels: [String?], words: [TimedWord], maxPause: Double = 0.3) -> Bool {
        guard gap.lowerBound > 0, gap.upperBound < labels.count,
              let before = labels[gap.lowerBound - 1], let after = labels[gap.upperBound], before == after else { return false }
        let pauseBefore = words[gap.lowerBound].start - words[gap.lowerBound - 1].end
        let pauseAfter = words[gap.upperBound].start - words[gap.upperBound - 1].end
        return pauseBefore <= maxPause && pauseAfter <= maxPause
    }

    /// The speakers before a gap, most recent first and each once; and the speaker right after it.
    public static func context(of gap: Range<Int>, labels: [String?]) -> (previous: [String], next: String?) {
        var previous: [String] = []
        var i = gap.lowerBound - 1
        while i >= 0, previous.count < 2 {
            if let label = labels[i], !previous.contains(label) { previous.append(label) }
            i -= 1
        }
        let next = labels[gap.upperBound...].lazy.compactMap { $0 }.first
        return (previous, next)
    }
}

// MARK: - Short replies

/// How a stretch the diarizer left unlabelled (usually a short reply such as "哦，好") gets its speaker.
public struct GapPolicy: Sendable {
    /// Below this length a stretch is a reply in a conversation: only the last two speakers are candidates and
    /// turn-taking counts. Longer stretches are matched against every speaker by voice alone.
    public var replySeconds = 3.0
    /// The candidate's voice must be at least this similar (cosine) to the speaker's average voice.
    public var minSimilarity = 0.3
    /// With one candidate only, a stricter bar.
    public var soleCandidateSimilarity = 0.45
    /// The winner must beat the runner-up by this much, after the turn-taking prior.
    public var margin = 0.08
    /// Added to the candidate who is not holding the floor: a backchannel usually comes from the listener.
    public var listenerPrior = 0.05
    /// Added to the speaker on both sides when the gap runs on from their words without a pause.
    public var continuationPrior = 0.12

    public init() {}
}

public enum GapResolver {
    /// Picks the speaker of a gap, or `.uncertain` when the voice and the turn-taking do not settle it.
    /// - `previous`: the last two distinct speakers before the gap, most recent first.
    /// - `next`: the speaker right after it.
    /// - `embedding`: the voice of the gap (nil when it could not be computed).
    public static func resolve(
        duration: Double,
        previous: [String],
        next: String?,
        embedding: [Float]?,
        centroids: [String: [Float]],
        continuation: Bool = false,
        policy: GapPolicy = GapPolicy()
    ) -> SpeakerTag {
        let isReply = duration < policy.replySeconds
        var candidates: [String]
        if isReply {
            candidates = Array(previous.prefix(2))
            if candidates.count < 2, let next, !candidates.contains(next) { candidates.append(next) }
        } else {
            candidates = centroids.keys.sorted()
        }
        guard !candidates.isEmpty else { return .uncertain }
        // The one holding the floor talks before and after the gap.
        let floor = isReply && previous.first != nil && previous.first == next ? previous.first : nil
        guard let embedding, !embedding.isEmpty else {
            // No voice to compare: words running on without a pause belong to the speaker around them; otherwise
            // only a conversation with one person in it is certain.
            if continuation, let floor { return .speaker(floor) }
            if Set(candidates).count == 1, previous.first == next, centroids.count <= 1 { return .speaker(candidates[0]) }
            return .uncertain
        }
        let scored = candidates.compactMap { id -> (id: String, similarity: Double, score: Double)? in
            guard let centroid = centroids[id] else { return nil }
            let similarity = cosine(embedding, centroid)
            var prior = 0.0
            if let floor {
                if continuation {
                    prior = id == floor ? policy.continuationPrior : 0
                } else {
                    prior = id != floor ? policy.listenerPrior : 0
                }
            }
            return (id, similarity, similarity + prior)
        }.sorted { $0.score > $1.score }
        guard let best = scored.first else { return .uncertain }
        if scored.count == 1 {
            return best.similarity >= policy.soleCandidateSimilarity ? .speaker(best.id) : .uncertain
        }
        guard best.similarity >= policy.minSimilarity, best.score - scored[1].score >= policy.margin else { return .uncertain }
        return .speaker(best.id)
    }

    public static func cosine(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in a.indices {
            dot += Double(a[i]) * Double(b[i])
            na += Double(a[i]) * Double(a[i])
            nb += Double(b[i]) * Double(b[i])
        }
        return na > 0 && nb > 0 ? dot / (na.squareRoot() * nb.squareRoot()) : 0
    }
}

// MARK: - One person in two clusters

/// A diarizer cluster: how long it talks, its average voice and voice samples from its longer turns.
public struct SpeakerCluster: Equatable, Sendable {
    public let id: String
    public let talkSeconds: Double
    public let centroid: [Float]
    public let samples: [[Float]]

    public init(id: String, talkSeconds: Double, centroid: [Float], samples: [[Float]]) {
        self.id = id
        self.talkSeconds = talkSeconds
        self.centroid = centroid
        self.samples = samples
    }
}

/// When two clusters are one person. Tuned to merge only when the evidence is strong: a wrong merge hides a
/// person, a missed one costs a click in the editor ("合并").
public struct MergePolicy: Sendable {
    /// Average voices at least this similar…
    public var centroidSimilarity = 0.6
    /// …and the smaller cluster's own turns sound nearly as much like the other cluster as like itself
    /// (similarity to the other average ÷ similarity to its own).
    public var sampleRatio = 0.85
    /// With fewer samples than this the ratio is not trusted; the averages must then be this similar.
    public var minSamples = 3
    public var centroidOnlySimilarity = 0.75
    /// With a speaker count given, clusters beyond it merge down to it while the evidence is at least this.
    public var hintSampleRatio = 0.6
    public var hintCentroidSimilarity = 0.4

    public init() {}
}

public enum SpeakerClusterMerger {
    /// Which cluster each cluster ends up in (id → id; ids that stay are left out).
    /// `countHint` is the number of people if the user gave it; it only lowers the bar for merging down to that
    /// number and never splits or forces a merge the voices do not support.
    public static func plan(_ clusters: [SpeakerCluster], countHint: Int? = nil, policy: MergePolicy = MergePolicy()) -> [String: String] {
        var groups = clusters.sorted { $0.talkSeconds > $1.talkSeconds }
        var mapping: [String: String] = [:]

        func evidence(_ small: SpeakerCluster, into big: SpeakerCluster) -> (centroid: Double, ratio: Double?) {
            let centroid = GapResolver.cosine(small.centroid, big.centroid)
            guard small.samples.count >= policy.minSamples else { return (centroid, nil) }
            let own = small.samples.map { GapResolver.cosine($0, small.centroid) }.reduce(0, +) / Double(small.samples.count)
            let other = small.samples.map { GapResolver.cosine($0, big.centroid) }.reduce(0, +) / Double(small.samples.count)
            return (centroid, own > 0 ? other / own : nil)
        }

        func bestPair(strict: Bool) -> (small: Int, big: Int, score: Double)? {
            var best: (Int, Int, Double)?
            for s in groups.indices.reversed() {
                for b in groups.indices where b < s {
                    let e = evidence(groups[s], into: groups[b])
                    let ok: Bool
                    let score: Double
                    if let ratio = e.ratio {
                        ok = strict
                            ? e.centroid >= policy.centroidSimilarity && ratio >= policy.sampleRatio
                            : e.centroid >= policy.hintCentroidSimilarity && ratio >= policy.hintSampleRatio
                        score = ratio
                    } else {
                        ok = e.centroid >= (strict ? policy.centroidOnlySimilarity : policy.centroidSimilarity)
                        score = e.centroid
                    }
                    if ok, best == nil || score > best!.2 { best = (s, b, score) }
                }
            }
            return best.map { ($0.0, $0.1, $0.2) }
        }

        func merge(_ s: Int, into b: Int) {
            let small = groups[s], big = groups[b]
            let total = small.talkSeconds + big.talkSeconds
            let weight = total > 0 ? Float(big.talkSeconds / total) : 0.5
            let centroid = zip(big.centroid, small.centroid).map { $0 * weight + $1 * (1 - weight) }
            groups[b] = SpeakerCluster(id: big.id, talkSeconds: total, centroid: centroid, samples: big.samples + small.samples)
            groups.remove(at: s)
            mapping[small.id] = big.id
            for (k, v) in mapping where v == small.id { mapping[k] = big.id }
        }

        while groups.count > 1, let pair = bestPair(strict: true) { merge(pair.small, into: pair.big) }
        if let hint = countHint, hint > 0 {
            while groups.count > hint, let pair = bestPair(strict: false) { merge(pair.small, into: pair.big) }
        }
        return mapping
    }
}

// MARK: - Labelled cues

public enum SpeakerCueLabeler {
    /// The label put in front of a line, in the transcript's language.
    public static func prefix(_ name: String, chinese: Bool) -> String {
        chinese ? "\(name)：" : "\(name): "
    }

    public static func defaultName(_ number: Int?, chinese: Bool) -> String {
        let n = number.map(String.init) ?? "?"
        return chinese ? "说话人 \(n)" : "Speaker \(n)"
    }

    static func isContent(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    /// Splits each cue where the speaker changes and puts the speaker's name in front of every line.
    /// Cue text and word text are matched character by character (punctuation and spaces ignored), so the cue
    /// text may differ a little from whisper's (tidied punctuation, corrected terms).
    /// - `fallback`: the speaker of a time span, for cues no word matched.
    public static func label(
        cues: [SubtitleCue],
        words: [TimedWord],
        tags: [SpeakerTag?],
        chinese: Bool,
        fallback: (Double, Double) -> SpeakerTag? = { _, _ in nil }
    ) -> (cues: [SubtitleCue], names: [String]) {
        // Word characters, each with its word.
        var wordChars: [Character] = []
        var wordOfChar: [Int] = []
        for (w, word) in words.enumerated() {
            for c in word.text where isContent(c) {
                wordChars.append(Character(c.lowercased()))
                wordOfChar.append(w)
            }
        }
        var cueChars: [Character] = []
        var cueOfChar: [(cue: Int, offset: Int)] = []
        let cueTexts = cues.map { Array($0.text) }
        for (ci, chars) in cueTexts.enumerated() {
            for (k, c) in chars.enumerated() where isContent(c) {
                cueChars.append(Character(c.lowercased()))
                cueOfChar.append((ci, k))
            }
        }
        // Match the two character streams; unmatched cue characters take the previous match.
        var matchedWord = [Int?](repeating: nil, count: cueChars.count)
        let diff = cueChars.difference(from: wordChars)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var wi = 0
        for ci in cueChars.indices where !inserted.contains(ci) {
            while removed.contains(wi) { wi += 1 }
            if wi < wordOfChar.count { matchedWord[ci] = wordOfChar[wi] }
            wi += 1
        }

        // Per cue: the tag and word of every character.
        var charTags = cueTexts.map { [SpeakerTag?](repeating: nil, count: $0.count) }
        var charWord = cueTexts.map { [Int?](repeating: nil, count: $0.count) }
        for (ci, place) in cueOfChar.enumerated() {
            guard let w = matchedWord[ci] else { continue }
            charWord[place.cue][place.offset] = w
            charTags[place.cue][place.offset] = tags.indices.contains(w) ? tags[w] : nil
        }

        var pieces: [(start: Double, end: Double, tag: SpeakerTag?, text: String)] = []
        for (ci, cue) in cues.enumerated() {
            let chars = cueTexts[ci]
            let span = SubtitleTiming.parse(cue.timing) ?? (0, 0)
            // Fill unmatched characters from the left, then the leading ones from the right.
            var filled = charTags[ci]
            var last: SpeakerTag?
            for k in filled.indices {
                if let tag = filled[k] { last = tag } else if isContent(chars[k]) || last != nil { filled[k] = last }
            }
            let firstTag = filled.compactMap { $0 }.first ?? fallback(span.start, span.end)
            for k in filled.indices where filled[k] == nil { filled[k] = firstTag }
            // A new piece starts at a spoken character whose speaker differs (punctuation stays with the words before it).
            var cuePieces: [(Int, Int, SpeakerTag?)] = []
            var start = 0
            var current = filled.first ?? firstTag
            for k in chars.indices.dropFirst() where isContent(chars[k]) && filled[k] != current {
                // Never inside a word: move the change to the nearest space or punctuation in the line.
                guard let cut = nearestBreak(chars, around: k, after: start) else { continue }
                if cut > start, cut < chars.count {
                    cuePieces.append((start, cut, current))
                    start = cut
                }
                current = filled[k]
            }
            if !chars.isEmpty { cuePieces.append((start, chars.count, current)) }
            // A piece made only of what moved with a break keeps the speaker most of its characters have.
            cuePieces = cuePieces.map { piece in
                var votes: [SpeakerTag: Int] = [:]
                for k in piece.0..<piece.1 where isContent(chars[k]) { if let tag = filled[k] { votes[tag, default: 0] += 1 } }
                let winner = votes.max { $0.value < $1.value || ($0.value == $1.value && $0.key == .uncertain) }?.key
                return (piece.0, piece.1, winner ?? piece.2)
            }
            // Neighbours with the same speaker join again.
            var joined: [(Int, Int, SpeakerTag?)] = []
            for piece in cuePieces {
                if let last = joined.last, last.2 == piece.2 { joined[joined.count - 1].1 = piece.1 } else { joined.append(piece) }
            }
            cuePieces = joined
            if cuePieces.isEmpty { cuePieces = [(0, chars.count, firstTag)] }
            for (p, piece) in cuePieces.enumerated() {
                let text = String(chars[piece.0..<piece.1]).trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                // Times between pieces come from the first word of the next piece.
                var pStart = span.start, pEnd = span.end
                if p > 0, let w = charWord[ci][piece.0..<piece.1].compactMap({ $0 }).first {
                    pStart = min(max(words[w].start, span.start), span.end)
                }
                if p + 1 < cuePieces.count, let w = charWord[ci][cuePieces[p + 1].0..<cuePieces[p + 1].1].compactMap({ $0 }).first {
                    pEnd = min(max(words[w].start, pStart), span.end)
                }
                pieces.append((pStart, pEnd, piece.2, text))
            }
        }

        // Number speakers by first appearance.
        var numbers: [String: Int] = [:]
        for piece in pieces {
            if case .speaker(let id)? = piece.tag, numbers[id] == nil { numbers[id] = numbers.count + 1 }
        }
        let names = numbers.sorted { $0.value < $1.value }.map { defaultName($0.value, chinese: chinese) }
        let out = pieces.enumerated().map { i, piece -> SubtitleCue in
            let name: String
            switch piece.tag {
            case .speaker(let id)?: name = defaultName(numbers[id], chinese: chinese)
            default: name = defaultName(nil, chinese: chinese)
            }
            return SubtitleCue(index: String(i + 1), timing: srtTiming(piece.start, piece.end), text: prefix(name, chinese: chinese) + piece.text)
        }
        return (out, names)
    }

    /// The start of the next word after a space or punctuation nearest to `k` (a piece starts there), or nil.
    static func nearestBreak(_ chars: [Character], around k: Int, after lower: Int) -> Int? {
        func isBreak(_ i: Int) -> Bool { i > lower && i < chars.count && isContent(chars[i]) && !isContent(chars[i - 1]) }
        if isBreak(k) { return k }
        for d in 1..<max(2, chars.count) {
            if isBreak(k - d) { return k - d }
            if isBreak(k + d) { return k + d }
            if k - d <= lower && k + d >= chars.count { break }
        }
        return nil
    }

    public static func srtTiming(_ start: Double, _ end: Double) -> String {
        func stamp(_ t: Double) -> String {
            let ms = Int((max(0, t) * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
        }
        return "\(stamp(start)) --> \(stamp(max(start, end)))"
    }
}
