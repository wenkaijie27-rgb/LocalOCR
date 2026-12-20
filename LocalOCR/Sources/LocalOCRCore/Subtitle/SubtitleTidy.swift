import Foundation

/// Clean-up applied to whisper's .srt before anything else reads it:
/// Chinese punctuation made full-width, no cue starting with punctuation, and long cues split
/// at clause boundaries with time shared out by length (whisper can emit 30–50 s cues in meetings).
public enum SubtitleTidy {
    /// A cue longer than this (seconds) or `maxChars` is split where it can be.
    public static let maxSeconds = 7.0

    public static func maxChars(chinese: Bool) -> Int { chinese ? 30 : 84 }

    /// `chinese` nil means decide from the text (more than a third CJK characters).
    public static func tidySRT(_ raw: String, chinese: Bool? = nil) -> String {
        let cues = TranslationService.parseSubtitleCues(raw, fileExtension: "srt")
        guard !cues.isEmpty else { return raw }
        let chinese = chinese ?? looksChinese(cues.map(\.text).joined())
        var out: [SubtitleCue] = []
        for cue in cues {
            let text = chinese ? normalizeChinesePunctuation(cue.text) : cue.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            out.append(contentsOf: split(SubtitleCue(index: cue.index, timing: cue.timing, text: text), chinese: chinese))
        }
        return SubtitleTermProcessor.renderSRT(cues: out)
    }

    /// Half-width , ? ! : ; between Chinese text become ，？！：；; punctuation at the start of a cue is dropped.
    public static func normalizeChinesePunctuation(_ text: String) -> String {
        let map: [Character: Character] = [",": "，", "?": "？", "!": "！", ":": "：", ";": "；"]
        let chars = Array(text)
        var result = ""
        for (i, c) in chars.enumerated() {
            if let full = map[c] {
                // Keep 1,000 and 3:30 as they are.
                let prev = i > 0 ? chars[i - 1] : " "
                let next: Character = i + 1 < chars.count ? chars[i + 1] : "\n"
                if prev.isNumber && next.isNumber {
                    // 1,000 and 3:30 stay; a list like 0.275,0.270 inside a Chinese line gets a Chinese comma.
                    if c == ",", !isThousandsSeparator(chars, at: i), chars.contains(where: isCJK) {
                        result.append(full)
                    } else {
                        result.append(c)
                    }
                    continue
                }
                // Next to Chinese, or in a Chinese line where it is not an English "word, word" (A16,A16 / 末尾的 ,).
                // An English phrase inside a Chinese line keeps its commas.
                let chineseLine = chars.contains(where: isCJK)
                if isCJK(prev) || isCJK(next) || (chineseLine && next != " " && !(prev.isNumber && next.isNumber)) {
                    result.append(full)
                    continue
                }
            }
            if c == " ", i > 0, "，？！：；。".contains(result.last ?? "x") { continue }
            result.append(c)
        }
        let leading: Set<Character> = ["，", "。", "、", "；", "：", "？", "！", ",", ".", ";", ":", " "]
        while let first = result.first, leading.contains(first) { result.removeFirst() }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// 1,000 yes; 0.275,0.270 (a list of numbers) no.
    static func isThousandsSeparator(_ chars: [Character], at i: Int) -> Bool {
        var j = i + 1, digitsAfter = 0
        while j < chars.count, chars[j].isNumber { digitsAfter += 1; j += 1 }
        guard digitsAfter == 3, j >= chars.count || chars[j] != "." else { return false }
        var k = i - 1
        while k >= 0, chars[k].isNumber { k -= 1 }
        return k < 0 || chars[k] != "."
    }

    static func looksChinese(_ text: String) -> Bool {
        let letters = text.filter { $0.isLetter }
        guard !letters.isEmpty else { return false }
        return Double(letters.filter(isCJK).count) / Double(letters.count) > 0.33
    }

    static func isCJK(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v)
    }

    /// Splits at sentence ends first, then clause marks, keeping each piece's share of the time.
    static func split(_ cue: SubtitleCue, chinese: Bool) -> [SubtitleCue] {
        guard let (start, end) = parseTiming(cue.timing) else { return [cue] }
        let limit = maxChars(chinese: chinese)
        let duration = end - start
        guard duration > maxSeconds || cue.text.count > limit else { return [cue] }

        let pieces = pack(clauses(cue.text, chinese: chinese), limit: limit, duration: duration)
        guard pieces.count > 1 else { return [cue] }
        let total = Double(pieces.reduce(0) { $0 + max(1, $1.count) })
        var t = start
        return pieces.enumerated().map { i, piece in
            let share = duration * Double(max(1, piece.count)) / total
            let s = t
            let e = i == pieces.count - 1 ? end : t + share
            t = e
            return SubtitleCue(index: cue.index, timing: "\(stamp(s)) --> \(stamp(e))", text: piece)
        }
    }

    /// Text cut after each 。？！ (and ，；： when needed), punctuation kept with the left side.
    static func clauses(_ text: String, chinese: Bool) -> [String] {
        let marks: Set<Character> = chinese ? ["。", "？", "！", "，", "；", "："] : [".", "?", "!", ",", ";", ":"]
        var parts: [String] = []
        var current = ""
        for c in text {
            current.append(c)
            if marks.contains(c) {
                parts.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { parts.append(rest) }
        return parts.filter { !$0.isEmpty }
    }

    /// Joins clauses back up to `limit` characters, aiming for pieces of about maxSeconds each.
    static func pack(_ clauses: [String], limit: Int, duration: Double) -> [String] {
        let totalChars = max(1, clauses.reduce(0) { $0 + $1.count })
        let wantedPieces = max(1, Int((duration / maxSeconds).rounded(.up)))
        let target = min(limit, max(8, totalChars / wantedPieces + 1))
        var out: [String] = []
        var current = ""
        for clause in clauses {
            if !current.isEmpty, current.count + clause.count > target {
                out.append(current)
                current = ""
            }
            current += clause
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    static func parseTiming(_ timing: String) -> (Double, Double)? {
        let parts = timing.components(separatedBy: " --> ")
        guard parts.count == 2, let a = seconds(parts[0]), let b = seconds(parts[1]), b >= a else { return nil }
        return (a, b)
    }

    static func seconds(_ s: String) -> Double? {
        let p = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ".", with: ",").split(separator: ":")
        guard p.count == 3, let h = Double(p[0]), let m = Double(p[1]) else { return nil }
        let sm = p[2].split(separator: ",")
        guard let sec = Double(sm[0]) else { return nil }
        let ms = sm.count > 1 ? (Double(sm[1]) ?? 0) / 1000 : 0
        return h * 3600 + m * 60 + sec + ms
    }

    static func stamp(_ t: Double) -> String {
        let totalMs = Int((t * 1000).rounded())
        let h = totalMs / 3_600_000, m = (totalMs / 60_000) % 60, s = (totalMs / 1000) % 60, ms = totalMs % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }
}
