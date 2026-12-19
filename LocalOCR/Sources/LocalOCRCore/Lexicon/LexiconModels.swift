import Foundation

// MARK: - Domain Lexicon 2.0 · Data model
//
// One entry = one concept. The same lexicon feeds every model in the app
// (Whisper, Apple Vision, MLX VLM OCR, MT/LLM translation, comics). Which
// entries take part is decided by the user's tree selection; which of those
// go *in front of* a model is decided by that model's injection budget; the
// rest go to the post-inference correction pool (see LexiconAllocator).

/// Where an entry is allowed to act.
public enum LexiconScope: String, CaseIterable, Codable, Hashable, Sendable {
    case subtitle
    case ocr
    case translation
    case comic

    public static let all: Set<LexiconScope> = Set(LexiconScope.allCases)
}

public struct LexiconEntry: Identifiable, Codable, Hashable, Sendable {
    /// Stable ID: `<nodeKey of its pack>#<canonical term>`.
    public let id: String
    /// Canonical spelling (温凯杰 / Kubernetes).
    public var term: String
    /// Known wrong spellings, aliases and sound/shape-alike forms.
    public var variants: [String]
    /// Preferred translation per BCP-47 target (`"en"`, `"zh-Hans"`), or `"*"` for any target.
    public var targets: [String: String]
    /// Tree node keys from root to the entry's leaf folder (e.g. `["cat:medical", "pack:thuocl-medical", "内科学"]`).
    public var path: [String]
    /// Pack author's base weight, 0…1.
    public var weight: Double
    /// Corpus frequency (THUOCL etc.), 0 when unknown.
    public var freq: Int
    public var scope: Set<LexiconScope>
    /// Names / brands: keep verbatim during translation.
    public var doNotTranslate: Bool

    public init(
        id: String,
        term: String,
        variants: [String] = [],
        targets: [String: String] = [:],
        path: [String],
        weight: Double = 0.5,
        freq: Int = 0,
        scope: Set<LexiconScope> = LexiconScope.all,
        doNotTranslate: Bool = false
    ) {
        self.id = id
        self.term = term
        self.variants = variants
        self.targets = targets
        self.path = path
        self.weight = weight
        self.freq = freq
        self.scope = scope
        self.doNotTranslate = doNotTranslate
    }

    /// Lower-cased canonical key used for personal statistics (shared across packs).
    public var statsKey: String { term.lowercased() }

    /// Translation for `targetLang`, falling back to language family (`zh-Hans` → `zh`) and `"*"`.
    public func target(for targetLang: String) -> String? {
        if let exact = targets[targetLang], !exact.isEmpty { return exact }
        let family = targetLang.split(separator: "-").first.map(String.init) ?? targetLang
        if let fam = targets[family], !fam.isEmpty { return fam }
        if let any = targets["*"], !any.isEmpty { return any }
        return doNotTranslate ? term : nil
    }
}

/// Per-term personal statistics (local only, never uploaded).
public struct LexiconPersonalStats: Codable, Hashable, Sendable {
    public var hits: Int
    public var corrections: Int
    public var lastHit: Date?
    /// Wrong spellings learned from the user's own corrections.
    public var learnedVariants: [String]

    public init(hits: Int = 0, corrections: Int = 0, lastHit: Date? = nil, learnedVariants: [String] = []) {
        self.hits = hits
        self.corrections = corrections
        self.lastHit = lastHit
        self.learnedVariants = learnedVariants
    }
}

/// Tri-state of a tree node.
public enum LexiconNodeState: String, Sendable {
    case all
    case partial
    case none
}

/// Selection is stored apart from entries so packs can be updated without losing it.
/// Rule resolution: explicit entry rule → nearest ancestor node rule → not selected.
public struct LexiconSelection: Codable, Hashable, Sendable {
    public var nodeRules: [String: Bool]
    public var entryRules: [String: Bool]
    public var pinned: Set<String>

    public init(nodeRules: [String: Bool] = [:], entryRules: [String: Bool] = [:], pinned: Set<String> = []) {
        self.nodeRules = nodeRules
        self.entryRules = entryRules
        self.pinned = pinned
    }

    public static func nodeKey(_ path: [String]) -> String { path.joined(separator: "/") }

    public func isSelected(_ entry: LexiconEntry) -> Bool {
        if let explicit = entryRules[entry.id] { return explicit }
        var depth = entry.path.count
        while depth > 0 {
            if let rule = nodeRules[Self.nodeKey(Array(entry.path.prefix(depth)))] { return rule }
            depth -= 1
        }
        return false
    }

    /// Select / deselect a whole subtree: clears every rule below it, then sets one rule on it.
    public mutating func setNode(_ path: [String], selected: Bool) {
        let key = Self.nodeKey(path)
        let prefix = key + "/"
        nodeRules = nodeRules.filter { $0.key != key && !$0.key.hasPrefix(prefix) }
        entryRules = entryRules.filter { !$0.key.hasPrefix(prefix) && !$0.key.hasPrefix(key + "#") }
        nodeRules[key] = selected
    }

    public mutating func setEntry(_ entry: LexiconEntry, selected: Bool) {
        entryRules[entry.id] = selected
        if !selected { pinned.remove(entry.id) }
    }

    public mutating func togglePin(_ entry: LexiconEntry) {
        if pinned.contains(entry.id) {
            pinned.remove(entry.id)
        } else {
            pinned.insert(entry.id)
            entryRules[entry.id] = true
        }
    }
}

/// A named selection ("每周例会", "心内科课程", "某漫画系列").
public struct LexiconPreset: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var selection: LexiconSelection

    public init(id: UUID = UUID(), name: String, selection: LexiconSelection) {
        self.id = id
        self.name = name
        self.selection = selection
    }
}

// MARK: - Per-model front-injection budget

public enum TermInjectionChannel: String, Codable, Sendable {
    /// whisper.cpp `--prompt` lead sentence.
    case whisperPrompt
    /// Apple Vision `customWords`.
    case visionCustomWords
    /// Free-prompt VLM (Qwen-VL / GLM-OCR): "可能出现的专有名词：…".
    case vlmPromptHint
    /// Hy-MT official terminology-intervention template ("A 翻译成 B").
    case mtTermTemplate
    /// LLM / BYOK system-prompt glossary of per-segment hits.
    case llmGlossary
    /// Fixed-task-prompt models (PaddleOCR-VL, DeepSeek-OCR): post-correction only.
    case none
}

public enum TermBudgetUnit: String, Codable, Sendable {
    case tokens
    case entries
    case entriesPerSegment
    case tokensPerSegment
}

public struct TermInjectionSpec: Hashable, Sendable {
    public let modelID: String
    public let displayName: String
    public let channel: TermInjectionChannel
    public let unit: TermBudgetUnit
    public let capacity: Int

    public init(modelID: String, displayName: String, channel: TermInjectionChannel, unit: TermBudgetUnit, capacity: Int) {
        self.modelID = modelID
        self.displayName = displayName
        self.channel = channel
        self.unit = unit
        self.capacity = capacity
    }

    public var isPerSegment: Bool { unit == .entriesPerSegment || unit == .tokensPerSegment }

    /// Whisper's prompt window is 224 tokens; keep 44 as headroom for the lead sentence.
    public static func whisper(modelID: String) -> TermInjectionSpec {
        TermInjectionSpec(
            modelID: modelID,
            displayName: "Whisper \(URL(fileURLWithPath: modelID).deletingPathExtension().lastPathComponent)",
            channel: .whisperPrompt,
            unit: .tokens,
            capacity: 180
        )
    }

    public static let appleVision = TermInjectionSpec(
        modelID: "apple-vision",
        displayName: "Apple Vision",
        channel: .visionCustomWords,
        unit: .entries,
        capacity: 300
    )

    /// PaddleOCR-VL / DeepSeek-OCR / dots.ocr / olmOCR are trained on fixed task prompts:
    /// injecting terms lowers accuracy, so they get post-correction only.
    public static func vlm(modelID: String) -> TermInjectionSpec {
        let name = URL(fileURLWithPath: modelID).lastPathComponent
        return TermInjectionSpec(
            modelID: modelID,
            displayName: name,
            channel: vlmAcceptsPromptHints(modelID) ? .vlmPromptHint : .none,
            unit: .tokens,
            capacity: vlmAcceptsPromptHints(modelID) ? 120 : 0
        )
    }

    public static func translation(engineKey: String, modelID: String) -> TermInjectionSpec {
        let low = modelID.lowercased()
        if engineKey == "mlx", low.contains("hy-mt") || low.contains("hy_mt") || low.contains("hunyuan") || low.contains("translategemma") {
            return TermInjectionSpec(
                modelID: modelID,
                displayName: URL(fileURLWithPath: modelID).lastPathComponent,
                channel: .mtTermTemplate,
                unit: .entriesPerSegment,
                capacity: 12
            )
        }
        if engineKey == "mlx" || engineKey == "openai_compat" {
            return TermInjectionSpec(
                modelID: modelID,
                displayName: modelID.isEmpty ? "LLM" : URL(fileURLWithPath: modelID).lastPathComponent,
                channel: .llmGlossary,
                unit: .tokensPerSegment,
                capacity: 400
            )
        }
        // Google / Microsoft / Apple: no prompt; terms are enforced by source pre-substitution.
        return TermInjectionSpec(modelID: engineKey, displayName: engineKey.capitalized, channel: .none, unit: .entriesPerSegment, capacity: 0)
    }

    public static func vlmAcceptsPromptHints(_ modelID: String) -> Bool {
        let low = modelID.lowercased()
        let fixedTask = ["paddleocr", "deepseek-ocr", "deepseek_ocr", "dots.ocr", "dots-ocr", "olmocr", "got-ocr", "nanonets-ocr"]
        if fixedTask.contains(where: { low.contains($0) }) { return false }
        let freePrompt = ["qwen", "glm", "gemma", "internvl", "minicpm", "llava", "smolvlm", "pixtral"]
        return freePrompt.contains(where: { low.contains($0) })
    }
}
