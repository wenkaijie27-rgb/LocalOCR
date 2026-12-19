import Foundation
import Observation

/// The app-wide domain lexicon: one place that every model reads terms from.
///
/// Sources (rebuilt into one `LexiconTree` whenever they change):
/// - installed term packs (`TermPackManager`) → `cat:<category>/pack:<id>/<entry.path…>`
/// - the user's own glossaries (`GlossaryStore`)  → `user/glossary:<uuid>`
/// - terms learned from the user's corrections     → `user/learned`
///
/// Selection, presets, personal statistics and learned terms persist in
/// `Application Support/LocalOCR/lexicon_state.json`.
@MainActor
@Observable
public final class LexiconStore {
    public private(set) var tree = LexiconTree(entries: [])
    public private(set) var selection = LexiconSelection()
    public private(set) var presets: [LexiconPreset] = []
    public private(set) var stats: [String: LexiconPersonalStats] = [:]
    public private(set) var learned: [LexiconEntry] = []
    /// Bumped whenever the tree or the selection changes (cache key for matchers / correctors).
    public private(set) var revision: Int = 0

    public static let userRootKey = "user"
    public static let learnedKey = "user/learned"

    @ObservationIgnored private let stateURL: URL
    @ObservationIgnored private weak var termPackManager: TermPackManager?
    @ObservationIgnored private weak var glossaryStore: GlossaryStore?
    @ObservationIgnored private var language: () -> AppLanguage
    @ObservationIgnored private var builtSignature: String = ""
    @ObservationIgnored private var caches: [String: AnyObject] = [:]
    @ObservationIgnored private var cacheRevision: Int = -1
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var countIndex: [String: (Int, Int)] = [:]
    @ObservationIgnored private var countIndexRevision: Int = -1

    private final class Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private struct PersistedState: Codable {
        var selection: LexiconSelection
        var presets: [LexiconPreset]
        var stats: [String: LexiconPersonalStats]
        var learned: [LexiconEntry]
    }

    public static var defaultStateURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("LocalOCR", isDirectory: true).appendingPathComponent("lexicon_state.json")
    }

    public init(
        termPackManager: TermPackManager?,
        glossaryStore: GlossaryStore?,
        stateURL: URL? = nil,
        language: @escaping () -> AppLanguage = { .zhHans }
    ) {
        self.stateURL = stateURL ?? Self.defaultStateURL
        self.termPackManager = termPackManager
        self.glossaryStore = glossaryStore
        self.language = language
        loadState()
        termPackManager?.onPackInstalled = { [weak self] id in
            guard let self, let pack = self.termPackManager?.installedPack(for: id) else { return }
            self.ensureFresh()
            self.setNode(Self.packPath(pack), selected: true)
        }
        termPackManager?.onPackRemoved = { [weak self] id in
            guard let self else { return }
            self.selection.nodeRules = self.selection.nodeRules.filter { !$0.key.contains("pack:\(id)") }
            self.selection.entryRules = self.selection.entryRules.filter { !$0.key.contains("pack:\(id)") }
            self.ensureFresh()
            self.scheduleSave()
        }
        ensureFresh()
    }

    // MARK: - Building

    public static func packPath(_ pack: InstalledTermPack) -> [String] {
        ["cat:\(pack.category.rawValue)", "pack:\(pack.id)"]
    }

    public static func glossaryPath(_ profileID: UUID) -> [String] {
        [userRootKey, "glossary:\(profileID.uuidString)"]
    }

    private func sourceSignature() -> String {
        let packs = termPackManager?.installedPacks.map { "\($0.id)@\($0.updatedAt.timeIntervalSince1970)" } ?? []
        var glossaryHasher = Hasher()
        for profile in glossaryStore?.profiles ?? [] {
            glossaryHasher.combine(profile)
        }
        return "\(termPackManager?.revision ?? 0)|\(packs.joined(separator: ","))|\(glossaryHasher.finalize())|\(learned.count)|\(language().rawValue)"
    }

    /// Rebuilds the tree if any source changed since the last build. Cheap when nothing changed.
    public func ensureFresh() {
        let sig = sourceSignature()
        guard sig != builtSignature else { return }
        builtSignature = sig
        rebuild()
    }

    private func rebuild() {
        let lang = language()
        var entries: [LexiconEntry] = []
        var names: [String: String] = [
            Self.userRootKey: L10n.t("我的词库", "My Lexicon", lang),
            Self.learnedKey: L10n.t("最近学习", "Recently Learned", lang),
        ]

        if let manager = termPackManager {
            for pack in manager.installedPacks {
                let base = Self.packPath(pack)
                names[base[0]] = pack.category.localizedTitle(lang)
                names[LexiconSelection.nodeKey(base)] = pack.name
                for item in manager.loadEntries(forPackIDs: [pack.id]) {
                    let term = item.term.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !term.isEmpty else { continue }
                    let path = base + (item.path ?? []).filter { !$0.isEmpty }
                    entries.append(LexiconEntry(
                        id: "\(LexiconSelection.nodeKey(base))#\(term)",
                        term: term,
                        variants: item.aliases.filter { $0 != term && !$0.isEmpty },
                        targets: item.targets ?? [:],
                        path: path,
                        weight: pack.isCustom ? 0.7 : 0.5,
                        freq: item.weight
                    ))
                }
            }
        }

        for profile in glossaryStore?.profiles ?? [] {
            let base = Self.glossaryPath(profile.id)
            names[LexiconSelection.nodeKey(base)] = profile.name
            for item in profile.entries {
                let term = item.source.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !term.isEmpty else { continue }
                let target = item.target.trimmingCharacters(in: .whitespacesAndNewlines)
                entries.append(LexiconEntry(
                    id: "\(LexiconSelection.nodeKey(base))#\(term)",
                    term: term,
                    targets: target.isEmpty ? [:] : ["*": target],
                    path: base,
                    weight: 0.8,
                    freq: 0,
                    doNotTranslate: target.isEmpty
                ))
            }
        }

        entries.append(contentsOf: learned)
        tree = LexiconTree(entries: entries, displayNames: names)
        revision += 1
    }

    // MARK: - Selection

    public func selectedEntries(scope: LexiconScope? = nil) -> [LexiconEntry] {
        ensureFresh()
        return tree.selectedEntries(selection, scope: scope)
    }

    public func isSelected(_ entry: LexiconEntry) -> Bool { selection.isSelected(entry) }

    /// Number of selected entries for a scope (cached per revision; cheap enough for view bodies).
    public func selectedCount(scope: LexiconScope? = nil) -> Int {
        let key = "count.\(scope?.rawValue ?? "all")"
        return cached(key) { Box(self.tree.selectedEntries(self.selection, scope: scope).count) }.value
    }

    public func state(ofNode key: String) -> LexiconNodeState {
        let c = nodeCounts(key)
        if c.total == 0 || c.selected == 0 { return .none }
        return c.selected == c.total ? .all : .partial
    }

    /// Selected/total entries under a node. One pass over the lexicon per revision, then O(1).
    public func nodeCounts(_ key: String) -> (selected: Int, total: Int) {
        if countIndexRevision != revision {
            var index: [String: (Int, Int)] = [:]
            for entry in tree.entries {
                let on = selection.isSelected(entry) ? 1 : 0
                var keyPath = ""
                for component in entry.path {
                    keyPath = keyPath.isEmpty ? component : keyPath + "/" + component
                    let cur = index[keyPath] ?? (0, 0)
                    index[keyPath] = (cur.0 + on, cur.1 + 1)
                }
            }
            countIndex = index
            countIndexRevision = revision
        }
        let c = countIndex[key] ?? (0, 0)
        return (c.0, c.1)
    }

    public func setNode(_ path: [String], selected: Bool) {
        selection.setNode(path, selected: selected)
        selectionChanged()
    }

    public func setEntry(_ entry: LexiconEntry, selected: Bool) {
        selection.setEntry(entry, selected: selected)
        selectionChanged()
    }

    public func togglePin(_ entry: LexiconEntry) {
        selection.togglePin(entry)
        selectionChanged()
    }

    public func isPackSelected(_ packID: String) -> Bool {
        guard let pack = termPackManager?.installedPack(for: packID) else { return false }
        return state(ofNode: LexiconSelection.nodeKey(Self.packPath(pack))) != .none
    }

    public func setPack(_ packID: String, selected: Bool) {
        guard let pack = termPackManager?.installedPack(for: packID) else { return }
        ensureFresh()
        setNode(Self.packPath(pack), selected: selected)
    }

    public func isGlossarySelected(_ profileID: UUID) -> Bool {
        ensureFresh()
        return state(ofNode: LexiconSelection.nodeKey(Self.glossaryPath(profileID))) != .none
    }

    public func setGlossary(_ profileID: UUID, selected: Bool) {
        ensureFresh()
        setNode(Self.glossaryPath(profileID), selected: selected)
    }

    public func replaceSelection(_ next: LexiconSelection) {
        selection = next
        selectionChanged()
    }

    private func selectionChanged() {
        revision += 1
        scheduleSave()
    }

    /// Restores selection / presets from a settings backup (presets merged by name).
    public func importBackup(selection imported: LexiconSelection?, presets importedPresets: [LexiconPreset]?) {
        if let imported { selection = imported }
        for preset in importedPresets ?? [] {
            presets.removeAll { $0.name == preset.name }
            presets.append(preset)
        }
        selectionChanged()
    }

    // MARK: - Presets

    @discardableResult
    public func savePreset(named name: String) -> LexiconPreset {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let preset = LexiconPreset(name: clean.isEmpty ? L10n.t("新预设", "New Preset", language()) : clean, selection: selection)
        presets.removeAll { $0.name == preset.name }
        presets.append(preset)
        scheduleSave()
        return preset
    }

    public func applyPreset(_ id: UUID) {
        guard let preset = presets.first(where: { $0.id == id }) else { return }
        replaceSelection(preset.selection)
    }

    public func deletePreset(_ id: UUID) {
        presets.removeAll { $0.id == id }
        scheduleSave()
    }

    // MARK: - Front / rear allocation

    public func allocation(
        for spec: TermInjectionSpec,
        scope: LexiconScope,
        sessionTerms: [String] = [],
        contextText: String? = nil
    ) -> LexiconAllocation {
        let selected = selectedEntries(scope: scope)
        var hitIDs = Set<String>()
        if let contextText, !contextText.isEmpty {
            hitIDs = Set(matcher(scope: scope).matchedEntries(in: contextText).map(\.id))
        }
        return LexiconAllocator.allocate(
            spec: spec,
            selected: selected,
            sessionTerms: sessionTerms,
            pinned: selection.pinned,
            contextHitIDs: hitIDs,
            stats: stats
        )
    }

    /// Static allocation for the budget bar (cached per revision and model).
    public func previewAllocation(for spec: TermInjectionSpec, scope: LexiconScope) -> LexiconAllocation {
        cached("alloc.\(scope.rawValue).\(spec.channel.rawValue).\(spec.modelID)") {
            Box(self.allocation(for: spec, scope: scope))
        }.value
    }

    public static func scope(for spec: TermInjectionSpec) -> LexiconScope {
        switch spec.channel {
        case .whisperPrompt: .subtitle
        case .visionCustomWords, .vlmPromptHint: .ocr
        case .mtTermTemplate, .llmGlossary: .translation
        case .none: spec.modelID == "google" || spec.modelID == "microsoft" ? .translation : .ocr
        }
    }

    /// Whisper `--prompt`: session hotwords first, then pinned and top-scored selected terms (≤180 tokens).
    public func whisperPrompt(sessionHotwords: String, language: SubtitleLanguage, modelID: String) -> String {
        let session = SubtitleTermProcessor.parseCustomHotwords(sessionHotwords).map(\.canonical)
        let alloc = allocation(for: .whisper(modelID: modelID), scope: .subtitle, sessionTerms: session)
        return LexiconAllocator.whisperPrompt(terms: alloc.frontTerms, language: language, budget: alloc.capacity)
    }

    /// Entries for the subtitle phonetic corrector: every selected subtitle term (front and rear),
    /// with learned variants folded into aliases.
    public func subtitleCorrectionEntries() -> [TermPackEntry] {
        selectedEntries(scope: .subtitle).map { entry in
            let learnedVariants = stats[entry.statsKey]?.learnedVariants ?? []
            return TermPackEntry(term: entry.term, aliases: entry.variants + learnedVariants, weight: max(1, entry.freq))
        }
    }

    /// Apple Vision `customWords`. With `contextText` (a fast first pass), terms that appear in it and
    /// terms from the subtree it hit most are ranked first ("domain-adaptive customWords").
    public func visionCustomWords(contextText: String? = nil) -> [String] {
        var contextIDs = Set<String>()
        if let contextText, !contextText.isEmpty {
            let hits = matcher(scope: .ocr).matchedEntries(in: contextText)
            contextIDs = Set(hits.map(\.id))
            if let topFolder = Self.dominantFolder(of: hits) {
                for entry in selectedEntries(scope: .ocr) where LexiconSelection.nodeKey(entry.path).hasPrefix(topFolder) {
                    contextIDs.insert(entry.id)
                }
            }
        }
        let alloc = LexiconAllocator.allocate(
            spec: .appleVision,
            selected: selectedEntries(scope: .ocr),
            pinned: selection.pinned,
            contextHitIDs: contextIDs,
            stats: stats
        )
        return alloc.frontTerms
    }

    /// Hint terms for a free-prompt VLM (empty for fixed-task models).
    public func vlmPromptHints(modelID: String, contextText: String? = nil) -> [String] {
        let spec = TermInjectionSpec.vlm(modelID: modelID)
        guard spec.channel == .vlmPromptHint else { return [] }
        return allocation(for: spec, scope: .ocr, contextText: contextText).frontTerms
    }

    /// Cached glyph corrector over every selected OCR term.
    public func ocrCorrector() -> LexiconGlyphCorrector? {
        let selected = selectedEntries(scope: .ocr)
        guard !selected.isEmpty else { return nil }
        return cached("glyph") {
            LexiconGlyphCorrector(entries: selected, learnedVariants: self.stats.mapValues(\.learnedVariants))
        }
    }

    public func matcher(scope: LexiconScope) -> LexiconMatcher {
        let selected = selectedEntries(scope: scope)
        return cached("matcher.\(scope.rawValue)") { LexiconMatcher(entries: selected) }
    }

    /// Translation lexicon sent to the backend as the `glossary` field: a JSON array of the selected
    /// translation-scope entries that carry a translation or must be kept verbatim. The backend
    /// retrieves per-segment hits from it (no more whole-table truncation).
    public func translationGlossaryPayload() -> String {
        let useful = selectedEntries(scope: .translation).filter { $0.doNotTranslate || !$0.targets.isEmpty }
        guard !useful.isEmpty else { return "" }
        let rows: [[String: Any]] = useful.prefix(20_000).map { entry in
            var row: [String: Any] = ["term": entry.term]
            if !entry.targets.isEmpty { row["targets"] = entry.targets }
            let variants = entry.variants + (stats[entry.statsKey]?.learnedVariants ?? [])
            if !variants.isEmpty { row["variants"] = variants }
            if entry.doNotTranslate { row["dnt"] = true }
            return row
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    /// Matcher over the same entries `translationGlossaryPayload` sends (for the Swift BYOK client).
    public func translationMatcher() -> LexiconMatcher {
        let useful = selectedEntries(scope: .translation).filter { $0.doNotTranslate || !$0.targets.isEmpty }
        return cached("matcher.translationTargets") { LexiconMatcher(entries: useful) }
    }

    // MARK: - Feedback loop (design 4.3)

    /// Records a user correction `wrong → right`. If `right` is a known term its learned variants and
    /// counters grow; otherwise a new entry is created under 我的词库 › 最近学习 and selected.
    @discardableResult
    public func learnCorrection(wrong: String, right: String) -> LexiconEntry? {
        let w = wrong.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = right.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.isEmpty, w != r else { return nil }
        ensureFresh()
        let key = r.lowercased()
        var stat = stats[key] ?? LexiconPersonalStats()
        if !w.isEmpty && !stat.learnedVariants.contains(w) {
            stat.learnedVariants.append(w)
        }
        stat.corrections += 1
        stat.hits += 1
        stat.lastHit = Date()
        stats[key] = stat

        if let existing = tree.entries.first(where: { $0.statsKey == key }) {
            if !selection.isSelected(existing) { selection.setEntry(existing, selected: true) }
            revision += 1
            scheduleSave()
            return existing
        }
        let path = [Self.userRootKey, "learned"]
        let entry = LexiconEntry(
            id: "\(Self.learnedKey)#\(r)",
            term: r,
            variants: w.isEmpty ? [] : [w],
            path: path,
            weight: 0.9
        )
        learned.append(entry)
        selection.setEntry(entry, selected: true)
        ensureFresh()
        revision += 1
        scheduleSave()
        return entry
    }

    /// Bumps personal hit counters for entries the pipeline actually used (ranking signal).
    public func recordHits(entryIDs: [String]) {
        guard !entryIDs.isEmpty else { return }
        let byID = Dictionary(tree.entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Date()
        for id in entryIDs {
            guard let entry = byID[id] else { continue }
            var stat = stats[entry.statsKey] ?? LexiconPersonalStats()
            stat.hits += 1
            stat.lastHit = now
            stats[entry.statsKey] = stat
        }
        scheduleSave()
    }

    public func removeLearned(_ entry: LexiconEntry) {
        learned.removeAll { $0.id == entry.id }
        selection.entryRules.removeValue(forKey: entry.id)
        selection.pinned.remove(entry.id)
        ensureFresh()
        scheduleSave()
    }

    // MARK: - Helpers

    private func cached<T: AnyObject>(_ key: String, build: () -> T) -> T {
        if cacheRevision != revision {
            caches.removeAll()
            cacheRevision = revision
        }
        if let hit = caches[key] as? T { return hit }
        let made = build()
        caches[key] = made
        return made
    }

    /// The deepest folder that holds the most hits (≥2) — the "domain" of the current text.
    static func dominantFolder(of hits: [LexiconEntry]) -> String? {
        guard hits.count >= 2 else { return nil }
        var counts: [String: Int] = [:]
        for entry in hits {
            for depth in 1...max(1, entry.path.count) where !entry.path.isEmpty {
                counts[LexiconSelection.nodeKey(Array(entry.path.prefix(depth))), default: 0] += 1
            }
        }
        return counts
            .filter { $0.value >= 2 }
            .max { a, b in a.value == b.value ? a.key.count < b.key.count : a.value < b.value }?
            .key
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: stateURL),
              let decoded = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        selection = decoded.selection
        presets = decoded.presets
        stats = decoded.stats
        learned = decoded.learned
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    public func saveNow() {
        let payload = PersistedState(selection: selection, presets: presets, stats: stats, learned: learned)
        do {
            try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(payload)
            try data.write(to: stateURL, options: .atomic)
        } catch {
            // Non-fatal persistence failure.
        }
    }
}
