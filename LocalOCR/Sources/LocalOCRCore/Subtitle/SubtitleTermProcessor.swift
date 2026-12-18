import Foundation

public struct CustomHotwordRule: Equatable, Sendable {
    public let canonical: String
    public let aliases: [String]
    public let isUserDefined: Bool

    public init(canonical: String, aliases: [String] = [], isUserDefined: Bool = true) {
        self.canonical = canonical
        self.aliases = aliases
        self.isUserDefined = isUserDefined
    }
}

public struct PhoneticCorrectionReport: Equatable, Sendable {
    public let correctedCues: [SubtitleCue]
    public let directReplacementCount: Int
    public let suspectCueIndices: Set<Int>
    public let matchedCandidateTerms: [String]
}

public enum SubtitleTermProcessor {
    // MARK: - Custom Hotwords Parsing

    public static func parseCustomHotwords(_ raw: String) -> [CustomHotwordRule] {
        let separators = CharacterSet(charactersIn: "\n\r,，;；\t")
        let tokens = raw.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var rules: [CustomHotwordRule] = []
        var seen = Set<String>()

        for token in tokens {
            if let arrow = token.range(of: "=>") ?? token.range(of: "->") {
                let wrong = String(token[..<arrow.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let right = String(token[arrow.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !right.isEmpty else { continue }
                let aliases = wrong.isEmpty ? [] : [wrong]
                rules.append(CustomHotwordRule(canonical: right, aliases: aliases, isUserDefined: true))
                seen.insert(right.lowercased())
            } else {
                let key = token.lowercased()
                if seen.insert(key).inserted {
                    rules.append(CustomHotwordRule(canonical: token, aliases: [], isUserDefined: true))
                }
            }
        }
        return rules
    }

    // MARK: - Stage A: Budget-Safe Whisper Initial Prompt Builder

    public static func buildWhisperPrompt(
        customHotwords: String,
        glossaryPrompt: String,
        enabledPackEntries: [TermPackEntry],
        language: SubtitleLanguage,
        maxChars: Int = 340
    ) -> String {
        var prioritized: [String] = []
        var seen = Set<String>()

        func appendTerm(_ raw: String) {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.count >= 2 else { return }
            let key = clean.lowercased()
            if seen.insert(key).inserted {
                prioritized.append(clean)
            }
        }

        // Priority 1: User-specified personal names & ad-hoc phrases ("只言片语") ALWAYS go first.
        for rule in parseCustomHotwords(customHotwords) {
            appendTerm(rule.canonical)
        }

        // Priority 2: Active translation glossary terms (canonical target/source names).
        if !glossaryPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parts = glossaryPrompt.components(separatedBy: CharacterSet(charactersIn: ";\n"))
            for part in parts {
                if let arrow = part.range(of: "->") {
                    let src = String(part[..<arrow.lowerBound]).trimmingCharacters(in: .whitespaces)
                    let tgt = String(part[arrow.upperBound...]).trimmingCharacters(in: .whitespaces)
                    appendTerm(src)
                    appendTerm(tgt)
                } else {
                    appendTerm(part)
                }
            }
        }

        // Priority 3: Top-weighted terms from enabled open-source term packs (bounded count).
        let sortedPack = enabledPackEntries.sorted { $0.weight > $1.weight }
        for entry in sortedPack.prefix(160) {
            appendTerm(entry.term)
        }

        guard !prioritized.isEmpty else { return "" }

        let containsCJK = prioritized.prefix(12).contains { containsChineseCharacters($0) }
        let prefix: String
        if (language == .zh || language == .auto) && containsCJK {
            prefix = "以下内容包含专有名词与人名："
        } else {
            prefix = "Proper nouns and terms: "
        }

        var output = prefix
        var count = 0
        for term in prioritized {
            let piece = count == 0 ? term : "，\(term)"
            if output.count + piece.count + 1 > maxChars {
                break
            }
            output += piece
            count += 1
        }
        guard count > 0 else {
            return String(prioritized[0].prefix(maxChars))
        }
        if !output.hasSuffix("。") && !output.hasSuffix(".") {
            output += containsCJK ? "。" : "."
        }
        return output
    }

    // MARK: - Stage B: Zero-Latency Local Phonetic & Alias Correction

    public static func applyLocalPhoneticCorrection(
        cues: [SubtitleCue],
        customHotwords: String,
        enabledPackEntries: [TermPackEntry]
    ) -> PhoneticCorrectionReport {
        guard !cues.isEmpty else {
            return PhoneticCorrectionReport(
                correctedCues: cues,
                directReplacementCount: 0,
                suspectCueIndices: [],
                matchedCandidateTerms: []
            )
        }

        let customRules = parseCustomHotwords(customHotwords)
        var exactAliases: [(alias: String, canonical: String, caseInsensitive: Bool)] = []
        var latinCustomTerms: [(canonical: String, lower: String)] = []
        var cjkCustomRules: [(canonical: String, exactPinyin: String, fuzzyPinyin: String, charCount: Int)] = []

        for rule in customRules {
            for alias in rule.aliases where !alias.isEmpty && alias != rule.canonical {
                let hasCJK = containsChineseCharacters(alias)
                exactAliases.append((alias, rule.canonical, !hasCJK))
            }
            let can = rule.canonical
            if containsChineseCharacters(can) {
                if chineseCharacterCount(can) >= 2 {
                    let exactPin = mandarinPinyinSyllables(can).joined(separator: " ")
                    let fuzzyPin = fuzzyMandarinKey(can)
                    if !exactPin.isEmpty {
                        cjkCustomRules.append((can, exactPin, fuzzyPin, can.count))
                    }
                }
            } else if can.count >= 3 {
                latinCustomTerms.append((can, can.lowercased()))
            }
        }

        // Open-source packs: build fast lookup for >= 3-char Chinese terms with unambiguous exact pinyin
        var packExactMap: [String: [String]] = [:]
        var packFuzzyTerms: [(canonical: String, fuzzy: String)] = []
        var packAliases: [(alias: String, canonical: String)] = []
        let topPack = enabledPackEntries.sorted { $0.weight > $1.weight }.prefix(3500)
        for entry in topPack {
            for alias in entry.aliases where !alias.isEmpty && alias != entry.term {
                packAliases.append((alias, entry.term))
            }
            let term = entry.term
            if containsChineseCharacters(term) {
                let cjkCount = chineseCharacterCount(term)
                if cjkCount >= 3 && term.count == cjkCount {
                    let exactPin = mandarinPinyinSyllables(term).joined(separator: " ")
                    if !exactPin.isEmpty {
                        packExactMap[exactPin, default: []].append(term)
                    }
                    let fuzzy = fuzzyMandarinKey(term)
                    if !fuzzy.isEmpty && packFuzzyTerms.count < 180 {
                        packFuzzyTerms.append((term, fuzzy))
                    }
                } else if cjkCount == 2 && term.count == 2 && packFuzzyTerms.count < 180 {
                    let fuzzy = fuzzyMandarinKey(term)
                    if !fuzzy.isEmpty {
                        packFuzzyTerms.append((term, fuzzy))
                    }
                }
            }
        }

        // Group unambiguous (>=3 char) pack exact pinyin mappings
        var unambiguousPackByLength: [Int: [String: String]] = [:]
        for (pin, candidates) in packExactMap {
            let unique = Array(Set(candidates))
            if unique.count == 1, let only = unique.first {
                unambiguousPackByLength[only.count, default: [:]][pin] = only
            }
        }

        var updatedCues = cues
        var replacementCount = 0
        var suspectIndices = Set<Int>()
        var matchedCandidates = Set<String>()

        for i in updatedCues.indices {
            var text = updatedCues[i].text

            // 1. User explicit alias=>canonical pairs
            for rule in exactAliases {
                let options: String.CompareOptions = rule.caseInsensitive ? [.caseInsensitive] : []
                if text.range(of: rule.alias, options: options) != nil {
                    let replaced = text.replacingOccurrences(of: rule.alias, with: rule.canonical, options: options)
                    if replaced != text {
                        text = replaced
                        replacementCount += 1
                    }
                }
            }

            // 2. Pack explicit aliases
            for pair in packAliases {
                if text.contains(pair.alias) {
                    text = text.replacingOccurrences(of: pair.alias, with: pair.canonical)
                    replacementCount += 1
                }
            }

            // 3. Latin custom proper nouns (word-boundary case normalization)
            for item in latinCustomTerms {
                let escaped = NSRegularExpression.escapedPattern(for: item.canonical)
                if let regex = try? NSRegularExpression(pattern: "\\b\(escaped)\\b", options: [.caseInsensitive]) {
                    let nsText = text as NSString
                    let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
                    if !matches.isEmpty {
                        var mutable = text
                        for m in matches.reversed() {
                            if let r = Range(m.range, in: mutable) {
                                let found = String(mutable[r])
                                if found != item.canonical {
                                    mutable.replaceSubrange(r, with: item.canonical)
                                    replacementCount += 1
                                }
                            }
                        }
                        text = mutable
                    }
                }
            }

            // 4. User custom Chinese names/terms: exact tone-agnostic homophone replacement + fuzzy suspect tagging
            for rule in cjkCustomRules {
                let result = replaceChineseHomophoneWindows(
                    in: text,
                    windowLength: rule.charCount,
                    targetByExactPinyin: [rule.exactPinyin: rule.canonical]
                )
                if result.replacements > 0 {
                    text = result.text
                    replacementCount += result.replacements
                }
                if containsFuzzyMatch(in: text, windowLength: rule.charCount, targetCanonical: rule.canonical, targetFuzzy: rule.fuzzyPinyin) {
                    suspectIndices.insert(i)
                    matchedCandidates.insert(rule.canonical)
                }
            }

            // 5. Open-source pack unambiguous >=3-char Chinese exact homophone replacement
            for (len, table) in unambiguousPackByLength.sorted(by: { $0.key > $1.key }) {
                let result = replaceChineseHomophoneWindows(
                    in: text,
                    windowLength: len,
                    targetByExactPinyin: table
                )
                if result.replacements > 0 {
                    text = result.text
                    replacementCount += result.replacements
                }
            }

            // 6. Fuzzy / 2-char ambiguous pack terms -> flag for On-Demand LLM proofreading
            if containsChineseCharacters(text) && !packFuzzyTerms.isEmpty {
                let cueFuzzy = fuzzyMandarinKey(text)
                for candidate in packFuzzyTerms.prefix(120) {
                    if !text.contains(candidate.canonical) && cueFuzzy.contains(candidate.fuzzy) {
                        suspectIndices.insert(i)
                        matchedCandidates.insert(candidate.canonical)
                    }
                }
            }

            let existingCue = updatedCues[i]
            updatedCues[i] = SubtitleCue(index: existingCue.index, timing: existingCue.timing, text: text)
        }

        // Also include all user custom terms as high-value candidate context whenever LLM runs
        if !suspectIndices.isEmpty {
            for rule in customRules {
                matchedCandidates.insert(rule.canonical)
            }
        }

        return PhoneticCorrectionReport(
            correctedCues: updatedCues,
            directReplacementCount: replacementCount,
            suspectCueIndices: suspectIndices,
            matchedCandidateTerms: Array(matchedCandidates).sorted()
        )
    }

    // MARK: - Stage C: Contextual LLM Proofreading (On-Demand / Always)

    public static func proofreadWithLLM(
        cues: [SubtitleCue],
        mode: SubtitleLLMProofreadMode,
        provider: SubtitleProofreadProvider,
        suspectCueIndices: Set<Int>,
        candidateTerms: [String],
        customHotwords: String,
        enabledPackEntries: [TermPackEntry],
        mlxBaseURL: URL?,
        mlxModel: String,
        apiBaseURL: String,
        apiKey: String,
        apiModel: String
    ) async -> (cues: [SubtitleCue], editedCount: Int) {
        guard mode != .off, !cues.isEmpty else {
            return (cues, 0)
        }

        var referenceTerms: [String] = []
        var seen = Set<String>()
        func addRef(_ t: String) {
            let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.count >= 2, seen.insert(clean.lowercased()).inserted else { return }
            referenceTerms.append(clean)
        }
        for rule in parseCustomHotwords(customHotwords) {
            addRef(rule.canonical)
        }
        for c in candidateTerms {
            addRef(c)
        }
        for entry in enabledPackEntries.sorted(by: { $0.weight > $1.weight }).prefix(60) {
            addRef(entry.term)
        }

        guard !referenceTerms.isEmpty else {
            return (cues, 0)
        }

        let targetIndices: [Int]
        switch mode {
        case .off:
            return (cues, 0)
        case .onDemand:
            guard !suspectCueIndices.isEmpty else {
                return (cues, 0)
            }
            var expanded = Set<Int>()
            for idx in suspectCueIndices {
                for offset in -1...1 {
                    let cand = idx + offset
                    if cues.indices.contains(cand) {
                        expanded.insert(cand)
                    }
                }
            }
            targetIndices = expanded.sorted()
        case .always:
            targetIndices = Array(cues.indices)
        }

        guard !targetIndices.isEmpty else {
            return (cues, 0)
        }

        var resultCues = cues
        var editedCount = 0

        let chunkSize = 25
        for start in stride(from: 0, to: targetIndices.count, by: chunkSize) {
            let slice = Array(targetIndices[start..<min(start + chunkSize, targetIndices.count)])
            let inputLines = slice.map { resultCues[$0].text }

            let proofreadLines: [String]?
            switch provider {
            case .localMLX:
                if let mlxBaseURL {
                    proofreadLines = await callLocalMLXProofread(
                        lines: inputLines,
                        terms: referenceTerms,
                        modelID: mlxModel,
                        baseURL: mlxBaseURL
                    )
                } else {
                    proofreadLines = nil
                }
            case .customAPI:
                proofreadLines = await callOpenAICompatProofread(
                    lines: inputLines,
                    terms: referenceTerms,
                    apiBaseURL: apiBaseURL,
                    apiKey: apiKey,
                    apiModel: apiModel
                )
            }

            if let updated = proofreadLines, updated.count == slice.count {
                for (localIdx, cueIdx) in slice.enumerated() {
                    let candidate = updated[localIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                    let existingCue = resultCues[cueIdx]
                    if !candidate.isEmpty && candidate != existingCue.text {
                        resultCues[cueIdx] = SubtitleCue(index: existingCue.index, timing: existingCue.timing, text: candidate)
                        editedCount += 1
                    }
                }
            }
        }

        return (resultCues, editedCount)
    }

    private struct MLXProofreadPayload: Encodable {
        let lines: [String]
        let terms: [String]
        let model_id: String
    }

    private struct MLXProofreadResponse: Decodable {
        let lines: [String]
    }

    private static func callLocalMLXProofread(
        lines: [String],
        terms: [String],
        modelID: String,
        baseURL: URL
    ) async -> [String]? {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/proofread_subtitles"))
        BackendAuth.authorize(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(MLXProofreadPayload(lines: lines, terms: terms, model_id: modelID))
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return try JSONDecoder().decode(MLXProofreadResponse.self, from: data).lines
        } catch {
            return nil
        }
    }

    private static func callOpenAICompatProofread(
        lines: [String],
        terms: [String],
        apiBaseURL: String,
        apiKey: String,
        apiModel: String
    ) async -> [String]? {
        let cleanBase = apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanBase.isEmpty,
              let endpoint = URL(string: cleanBase.hasSuffix("/chat/completions") ? cleanBase : "\(cleanBase)/chat/completions") else {
            return nil
        }

        let numbered = lines.enumerated().map { "[\($0.offset)] \($0.element)" }.joined(separator: "\n")
        let sysPrompt = "You are a precise ASR subtitle terminology & proper-noun proofreader. Fix ONLY homophone typos, personal names, and terminology using the reference terms. Preserve exact [N] line numbering 1-to-1 and keep original language unchanged."
        let userPrompt = "Reference terms: \(terms.prefix(120).joined(separator: ", "))\n\nReturn strictly `[N] corrected line` for each line:\n\(numbered)"

        let body: [String: Any] = [
            "model": apiModel.isEmpty ? "deepseek-chat" : apiModel,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": sysPrompt],
                ["role": "user", "content": userPrompt],
            ],
        ]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: body) else { return nil }

        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = jsonData

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let msg = choices.first?["message"] as? [String: Any],
                  let content = msg["content"] as? String else {
                return nil
            }
            let stripped = content.replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: .regularExpression)
            var parsed: [Int: String] = [:]
            for line in stripped.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("["),
                      let closeBracket = trimmed.firstIndex(of: "]"),
                      let idx = Int(trimmed[trimmed.index(after: trimmed.startIndex)..<closeBracket]) else {
                    continue
                }
                let text = String(trimmed[trimmed.index(after: closeBracket)...]).trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    parsed[idx] = text
                }
            }
            guard !parsed.isEmpty else { return nil }
            return lines.indices.map { idx in parsed[idx] ?? lines[idx] }
        } catch {
            return nil
        }
    }

    // MARK: - Subtitle Format Serializers

    public static func renderSRT(cues: [SubtitleCue]) -> String {
        cues.enumerated().map { idx, cue in
            "\(idx + 1)\n\(cue.timing)\n\(cue.text)"
        }.joined(separator: "\n\n") + "\n"
    }

    public static func renderVTT(cues: [SubtitleCue]) -> String {
        let body = cues.map { cue in
            let vttTiming = cue.timing.replacingOccurrences(of: ",", with: ".")
            return "\(vttTiming)\n\(cue.text)"
        }.joined(separator: "\n\n")
        return "WEBVTT\n\n\(body)\n"
    }

    public static func renderTXT(cues: [SubtitleCue]) -> String {
        cues.map(\.text).joined(separator: "\n") + "\n"
    }

    // MARK: - Pinyin & Phonetic Helpers

    public static func mandarinPinyinSyllables(_ text: String) -> [String] {
        let mutable = NSMutableString(string: text)
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
        let ascii = (mutable as String).lowercased()
        return ascii
            .split(whereSeparator: { !$0.isLetter })
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    public static func fuzzyMandarinKey(_ text: String) -> String {
        mandarinPinyinSyllables(text).map { syl in
            var s = syl
            if s.hasPrefix("zh") { s = "z" + s.dropFirst(2) }
            else if s.hasPrefix("ch") { s = "c" + s.dropFirst(2) }
            else if s.hasPrefix("sh") { s = "s" + s.dropFirst(2) }
            if s.hasSuffix("ang") { s = String(s.dropLast()) }
            else if s.hasSuffix("eng") { s = String(s.dropLast()) }
            else if s.hasSuffix("ing") { s = String(s.dropLast()) }
            return s
        }.joined(separator: " ")
    }

    private static func containsChineseCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func chineseCharacterCount(_ text: String) -> Int {
        text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
    }

    private static func replaceChineseHomophoneWindows(
        in text: String,
        windowLength: Int,
        targetByExactPinyin: [String: String]
    ) -> (text: String, replacements: Int) {
        let chars = Array(text)
        guard chars.count >= windowLength, windowLength >= 2, !targetByExactPinyin.isEmpty else {
            return (text, 0)
        }
        var output = ""
        var i = 0
        var replacements = 0

        while i < chars.count {
            if i + windowLength <= chars.count {
                let slice = chars[i..<(i + windowLength)]
                let allHan = slice.allSatisfy { ch in
                    guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
                    return (0x4E00...0x9FFF).contains(scalar.value)
                }
                if allHan {
                    let windowStr = String(slice)
                    let pin = mandarinPinyinSyllables(windowStr).joined(separator: " ")
                    if let canonical = targetByExactPinyin[pin], canonical != windowStr {
                        output += canonical
                        i += windowLength
                        replacements += 1
                        continue
                    }
                }
            }
            output.append(chars[i])
            i += 1
        }
        return (output, replacements)
    }

    private static func containsFuzzyMatch(
        in text: String,
        windowLength: Int,
        targetCanonical: String,
        targetFuzzy: String
    ) -> Bool {
        guard !text.contains(targetCanonical), !targetFuzzy.isEmpty else { return false }
        let chars = Array(text)
        guard chars.count >= windowLength else { return false }
        for i in 0...(chars.count - windowLength) {
            let slice = chars[i..<(i + windowLength)]
            let allHan = slice.allSatisfy { ch in
                guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
                return (0x4E00...0x9FFF).contains(scalar.value)
            }
            if allHan {
                let windowStr = String(slice)
                if fuzzyMandarinKey(windowStr) == targetFuzzy {
                    return true
                }
            }
        }
        return false
    }
}
