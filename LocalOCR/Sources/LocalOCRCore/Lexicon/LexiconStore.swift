import Foundation
import Observation

/// A wrong → right pair learned from the user's own corrections (「学到的纠错」).
public struct LearnedCorrection: Codable, Hashable, Sendable, Identifiable {
    /// Correct spelling.
    public var right: String
    /// Wrong spellings the user corrected into `right`.
    public var wrong: [String]
    /// True when `right` was not in any term source and was added under 我的词库 › 学到的.
    public var isNewTerm: Bool
    public var updatedAt: Date

    public var id: String { right.lowercased() }

    public init(right: String, wrong: [String], isNewTerm: Bool, updatedAt: Date = Date()) {
        self.right = right
        self.wrong = wrong
        self.isNewTerm = isNewTerm
        self.updatedAt = updatedAt
    }
}

/// One post-correction the app applied (「后置纠错」 log).
public struct LexiconCorrectionRecord: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public let original: String
    public let replacement: String
    public let source: String
    public let date: Date
}

/// The app-wide domain lexicon: one place that every model reads terms from.
///
/// Sources (rebuilt into one `LexiconTree` whenever they change):
/// - installed term sources (`TermPackManager`)   → `cat:<category>/pack:<id>/<entry.path…>`
/// - the user's own tables (`GlossaryStore`)       → `user/glossary:<uuid>`
/// - terms learned from the user's corrections      → `user/learned`
///
/// What the user creates is stored as files in `Library/` (see `UserLibrary`): scene presets one file
/// each, learned corrections in `Learned Corrections.json`. Selection, personal statistics and layer
/// settings persist in `lexicon_state.json`.
@MainActor
@Observable
public final class LexiconStore {
    public private(set) var tree = LexiconTree(entries: [])
    public private(set) var selection = LexiconSelection()
    public private(set) var scenePresets: [ScenePreset] = []
    public private(set) var unreadablePresetFiles: [URL] = []
    /// The scene preset last applied (shown wherever 本次专属词 are edited).
    public private(set) var activeScenePresetID: UUID?
    public private(set) var stats: [String: LexiconPersonalStats] = [:]
    public private(set) var learnedCorrections: [LearnedCorrection] = []
    public private(set) var learned: [LexiconEntry] = []
    /// Share of a model's front budget that 本次专属词 may take before the other layers (0.05…1).
    public private(set) var sessionShare: Double = 0.4
    /// Termness threshold below which words count as everyday words.
    public private(set) var termnessThreshold: Double = LexiconTermness.defaultThreshold
    /// `original→replacement` pairs never to apply again.
    public private(set) var blockedCorrections: Set<String> = []
    /// Last terms the pipelines found in real content (动态命中词), newest first.
    public private(set) var recentHits: [LexiconHitRecord] = []
    /// Last post-corrections the pipelines applied, newest first.
    public private(set) var recentCorrections: [LexiconCorrectionRecord] = []
    /// Short status line for the last bulk action (shown by the lexicon pages).
    public var lastNotice: String?
    /// Bumped whenever the tree or the selection changes (cache key for matchers / correctors).
    public private(set) var revision: Int = 0

    public static let userRootKey = "user"
    public static let learnedKey = "user/learned"
    /// How many terms of a freshly installed source are selected by default (the most term-like).
    public static let defaultInstallSelectionCap = 2_000

    @ObservationIgnored private let stateURL: URL
    @ObservationIgnored public let libraryURL: URL
    @ObservationIgnored private var presetFolder: LibraryFolder<ScenePreset>
    @ObservationIgnored private var learnedSignature: String = ""
    @ObservationIgnored private weak var termPackManager: TermPackManager?
    @ObservationIgnored private weak var glossaryStore: GlossaryStore?
    @ObservationIgnored private var language: () -> AppLanguage
    @ObservationIgnored private var builtSignature: String = ""
    @ObservationIgnored private var caches: [String: AnyObject] = [:]
    @ObservationIgnored private var cacheRevision: Int = -1
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var countIndex: [String: (Int, Int)] = [:]
    @ObservationIgnored private var countIndexRevision: Int = -1
    @ObservationIgnored private var termDefaultsApplied: Set<String> = []

    private final class Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private struct PersistedState: Codable {
        var selection: LexiconSelection
        var stats: [String: LexiconPersonalStats]
        var activeScenePresetID: UUID?
        var sessionShare: Double?
        var termnessThreshold: Double?
        var blockedCorrections: [String]?
        /// Packs whose default (term-like-only) selection was applied.
        var termDefaultsApplied: [String]?
        // Legacy fields, migrated into Library/ on first load.
        var presets: [ScenePreset]?
        var learned: [LexiconEntry]?
    }

    public static var defaultStateURL: URL {
        UserLibrary.appSupportURL.appendingPathComponent("lexicon_state.json")
    }

    public init(
        termPackManager: TermPackManager?,
        glossaryStore: GlossaryStore?,
        stateURL: URL? = nil,
        libraryURL: URL? = nil,
        language: @escaping () -> AppLanguage = { .zhHans }
    ) {
        let state = stateURL ?? Self.defaultStateURL
        self.stateURL = state
        let library = libraryURL ?? (stateURL == nil ? UserLibrary.defaultRootURL : state.deletingLastPathComponent().appendingPathComponent("Library", isDirectory: true))
        self.libraryURL = library
        self.presetFolder = LibraryFolder(directoryURL: library.appendingPathComponent(UserLibrary.scenePresetsFolder, isDirectory: true))
        self.termPackManager = termPackManager
        self.glossaryStore = glossaryStore
        self.language = language
        loadState()
        reloadScenePresets()
        loadLearnedFile()
        termPackManager?.onPackInstalled = { [weak self] id in
            guard let self, let pack = self.termPackManager?.installedPack(for: id) else { return }
            self.ensureFresh()
            self.termDefaultsApplied.insert(id)
            if pack.kind == "tree" {
                // Curated trees hold thousands of terms in folders: nothing is checked until the user
                // picks the folders they need (医学 › 疾病 › 心血管疾病).
                self.selection.setNode(Self.packPath(pack), selected: false)
                self.selectionChanged()
                self.lastNotice = L10n.t(
                    "「\(pack.name)」已安装（\(pack.termCount.formatted()) 个词），还没有勾选：在词库树里只勾你需要的文件夹。",
                    "\"\(pack.name)\" installed (\(pack.termCount.formatted()) terms), nothing checked yet: check only the folders you need in the tree.",
                    self.language()
                )
                self.scheduleSave()
                return
            }
            let excluded = self.applyTermDefaults(packPath: Self.packPath(pack), cap: Self.selectionCap(for: pack))
            if excluded > 0 {
                self.lastNotice = L10n.t(
                    "「\(pack.name)」已启用；按专业程度只勾选了最像术语的词，\(excluded) 个通用词或排名靠后的词未勾选（可在词库树里全选找回）。",
                    "\"\(pack.name)\" enabled; only the most term-like words are checked, \(excluded) common or low-ranked words are not (select all in the tree to restore).",
                    self.language()
                )
            }
            self.scheduleSave()
        }
        termPackManager?.onPackRemoved = { [weak self] id in
            guard let self else { return }
            self.selection.nodeRules = self.selection.nodeRules.filter { !$0.key.contains("pack:\(id)") }
            self.selection.entryRules = self.selection.entryRules.filter { !$0.key.contains("pack:\(id)") }
            self.selection.pinned = self.selection.pinned.filter { !$0.contains("pack:\(id)") }
            self.termDefaultsApplied.remove(id)
            self.ensureFresh()
            self.scheduleSave()
        }
        ensureFresh()
        migrateWholePackSelectionsIfNeeded()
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
        return "\(termPackManager?.revision ?? 0)|\(packs.joined(separator: ","))|\(glossaryStore?.revision ?? 0)|\(learned.map(\.term).joined(separator: ","))|\(language().rawValue)"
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
            Self.learnedKey: L10n.t("学到的纠错", "Learned", lang),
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
                        freq: item.weight,
                        termness: (pack.isCustom || pack.kind == "tree") ? 1 : LexiconTermness.score(term)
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

    /// How many distinct terms one spelling has across sources (same word installed from several sources).
    public func sourceCount(of entry: LexiconEntry) -> Int {
        let index: Box<[String: Int]> = cached("sourceCounts") {
            var counts: [String: Int] = [:]
            for e in self.tree.entries { counts[e.statsKey, default: 0] += 1 }
            return Box(counts)
        }
        return index.value[entry.statsKey] ?? 1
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

    /// Bulk check / uncheck (one revision bump, one save).
    public func setEntries(_ entries: [LexiconEntry], selected: Bool) {
        guard !entries.isEmpty else { return }
        for entry in entries { selection.setEntry(entry, selected: selected) }
        compactRules()
        selectionChanged()
    }

    /// Flips every given entry.
    public func invertEntries(_ entries: [LexiconEntry]) {
        guard !entries.isEmpty else { return }
        for entry in entries { selection.setEntry(entry, selected: !selection.isSelected(entry)) }
        compactRules()
        selectionChanged()
    }

    /// Checks exactly the entries of a folder whose termness is at least `threshold`.
    public func selectByTermness(in nodePath: [String], threshold: Double) -> (selected: Int, cleared: Int) {
        ensureFresh()
        let key = LexiconSelection.nodeKey(nodePath)
        let entries = tree.entries(in: key, recursive: true)
        selection.setNode(nodePath, selected: false)
        var on = 0
        for entry in entries where entry.termness >= threshold {
            selection.entryRules[entry.id] = true
            on += 1
        }
        compactRules()
        selectionChanged()
        return (on, entries.count - on)
    }

    /// Drops per-entry rules that agree with what the folder rules already say (keeps the state file small).
    private func compactRules() {
        let byID: Box<[String: LexiconEntry]> = cached("entriesByID") {
            Box(Dictionary(self.tree.entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
        }
        for (id, value) in selection.entryRules {
            guard let entry = byID.value[id] else { continue }
            if selection.inheritedSelection(entry) == value {
                selection.entryRules.removeValue(forKey: id)
            }
        }
    }

    public func togglePin(_ entry: LexiconEntry) {
        selection.togglePin(entry)
        selectionChanged()
    }

    public func unpin(_ ids: Set<String>) {
        selection.pinned.subtract(ids)
        selectionChanged()
    }

    public func pin(_ entries: [LexiconEntry]) {
        for entry in entries {
            selection.pinned.insert(entry.id)
            selection.entryRules[entry.id] = true
        }
        selectionChanged()
    }

    public var pinnedEntries: [LexiconEntry] {
        ensureFresh()
        let ids = selection.pinned
        return tree.entries.filter { ids.contains($0.id) }
    }

    /// How many terms of one installed source are checked.
    public func selectedCount(inPack packID: String) -> Int {
        guard let pack = termPackManager?.installedPack(for: packID) else { return 0 }
        let key = LexiconSelection.nodeKey(Self.packPath(pack))
        return cached("packCount.\(packID)") {
            Box(self.tree.entries(in: key, recursive: true).filter { self.selection.isSelected($0) }.count)
        }.value
    }

    public func isPackSelected(_ packID: String) -> Bool {
        guard let pack = termPackManager?.installedPack(for: packID) else { return false }
        return state(ofNode: LexiconSelection.nodeKey(Self.packPath(pack))) != .none
    }

    public func setPack(_ packID: String, selected: Bool) {
        guard let pack = termPackManager?.installedPack(for: packID) else { return }
        ensureFresh()
        if selected, !pack.isCustom {
            _ = applyTermDefaults(packPath: Self.packPath(pack), cap: Self.selectionCap(for: pack))
        } else {
            setNode(Self.packPath(pack), selected: selected)
        }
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

    /// Frequency lists (THUOCL) are capped: their long tail is noise. Dictionaries keep every term-like word.
    static func selectionCap(for pack: InstalledTermPack) -> Int? {
        let frequency = pack.format == .thuoclTSV || (pack.format == nil && pack.id.hasPrefix("thuocl"))
        return frequency ? defaultInstallSelectionCap : nil
    }

    /// Default selection of a source: only words whose termness passes the threshold (everyday words
    /// stay unchecked), at most `cap` of them. Returns how many words were left unchecked.
    @discardableResult
    func applyTermDefaults(packPath: [String], cap: Int?) -> Int {
        let key = LexiconSelection.nodeKey(packPath)
        let entries = tree.entries(in: key, recursive: true)
        guard !entries.isEmpty else { return 0 }
        selection.setNode(packPath, selected: false)
        let ranked = entries
            .filter { $0.termness >= termnessThreshold }
            .sorted { ($0.termness * log(2 + Double($0.freq))) > ($1.termness * log(2 + Double($1.freq))) }
            .prefix(cap ?? Int.max)
        if ranked.count == entries.count {
            selection.setNode(packPath, selected: true)
        } else {
            for entry in ranked { selection.entryRules[entry.id] = true }
        }
        selectionChanged()
        return entries.count - ranked.count
    }

    /// One-time: sources installed before termness existed were selected whole (18k everyday words
    /// included). Re-apply the term-like default to those that the user never fine-tuned.
    private func migrateWholePackSelectionsIfNeeded() {
        guard let manager = termPackManager, LexiconTermness.isAvailable else { return }
        var notices: [String] = []
        for pack in manager.installedPacks where !pack.isCustom && pack.kind != "tree" && !termDefaultsApplied.contains(pack.id) {
            let path = Self.packPath(pack)
            let key = LexiconSelection.nodeKey(path)
            let untouched = selection.nodeRules[key] == true
                && !selection.entryRules.keys.contains { $0.hasPrefix(key + "#") || $0.hasPrefix(key + "/") }
            termDefaultsApplied.insert(pack.id)
            guard untouched else { continue }
            let excluded = applyTermDefaults(packPath: path, cap: Self.selectionCap(for: pack))
            if excluded > 0 { notices.append("\(pack.name)：\(excluded)") }
        }
        if !notices.isEmpty {
            lastNotice = L10n.t(
                "已按专业程度重新勾选已安装的词库源，只保留最像术语的词（未勾选的通用词数 · \(notices.joined(separator: "，"))）。在词库树里可以全选找回。",
                "Installed sources now keep only their most term-like words checked (\(notices.joined(separator: ", ")) left unchecked). Select all in the tree to restore.",
                language()
            )
        }
        scheduleSave()
    }

    // MARK: - Layer settings

    public func setSessionShare(_ value: Double) {
        sessionShare = min(1, max(0.05, value))
        revision += 1
        scheduleSave()
    }

    public func setTermnessThreshold(_ value: Double) {
        termnessThreshold = min(0.95, max(0, value))
        scheduleSave()
    }

    // MARK: - Settings backup

    /// Restores selection / scene presets from a settings backup (presets merged by name).
    public func importBackup(selection imported: LexiconSelection?, presets importedPresets: [ScenePreset]?) {
        if let imported { selection = imported }
        for preset in importedPresets ?? [] {
            if let existing = scenePresets.first(where: { $0.name == preset.name }) {
                var merged = preset
                merged = ScenePreset(id: existing.id, name: preset.name, sessionTerms: preset.sessionTerms, selection: preset.selection, note: preset.note)
                writePreset(merged)
            } else {
                writePreset(preset)
            }
        }
        selectionChanged()
    }

    // MARK: - Scene presets (files)

    public var scenePresetsDirectoryURL: URL { presetFolder.directoryURL }

    public func scenePresetFileURL(_ id: UUID) -> URL? { presetFolder.fileURL(for: id) }

    public var activeScenePreset: ScenePreset? {
        activeScenePresetID.flatMap { id in scenePresets.first { $0.id == id } }
    }

    private func reloadScenePresets() {
        let loaded = presetFolder.loadAll()
        scenePresets = loaded.items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        unreadablePresetFiles = loaded.unreadable
    }

    private func writePreset(_ preset: ScenePreset) {
        var stamped = preset
        stamped.updatedAt = Date()
        if let idx = scenePresets.firstIndex(where: { $0.id == preset.id }) {
            scenePresets[idx] = stamped
        } else {
            scenePresets.append(stamped)
            scenePresets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        _ = try? presetFolder.write(stamped)
    }

    private func uniquePresetName(_ base: String, excluding id: UUID? = nil) -> String {
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = clean.isEmpty ? L10n.t("新场景", "New Scene", language()) : clean
        var name = root
        var n = 2
        while scenePresets.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            name = "\(root) \(n)"
            n += 1
        }
        return name
    }

    /// Saves a new scene from what is in effect now.
    @discardableResult
    public func createScenePreset(name: String, sessionTerms: String, includeSelection: Bool) -> ScenePreset {
        let preset = ScenePreset(
            name: uniquePresetName(name),
            sessionTerms: sessionTerms.trimmingCharacters(in: .whitespacesAndNewlines),
            selection: includeSelection ? selection : nil
        )
        writePreset(preset)
        activeScenePresetID = preset.id
        scheduleSave()
        return preset
    }

    /// Edits a scene in place (name / 本次专属词 / note / whether it carries a tree selection).
    public func updateScenePreset(_ id: UUID, name: String? = nil, sessionTerms: String? = nil, note: String? = nil, selection newSelection: LexiconSelection?? = nil) {
        guard var preset = scenePresets.first(where: { $0.id == id }) else { return }
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preset.name = uniquePresetName(name, excluding: id)
        }
        if let sessionTerms { preset.sessionTerms = sessionTerms.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let note { preset.note = note }
        if let newSelection { preset.selection = newSelection }
        writePreset(preset)
    }

    /// Overwrites a scene with what is in effect now (本次专属词 and, if the scene carries one, the tree selection).
    public func overwriteScenePreset(_ id: UUID, sessionTerms: String) {
        guard let preset = scenePresets.first(where: { $0.id == id }) else { return }
        updateScenePreset(id, sessionTerms: sessionTerms, selection: .some(preset.selection == nil ? nil : selection))
    }

    @discardableResult
    public func duplicateScenePreset(_ id: UUID) -> ScenePreset? {
        guard let source = scenePresets.first(where: { $0.id == id }) else { return nil }
        var copy = source.withNewID()
        copy.name = uniquePresetName(source.name + L10n.t(" 副本", " copy", language()))
        writePreset(copy)
        return copy
    }

    /// Returns the scene to apply; the caller puts `sessionTerms` into the 本次专属词 box.
    @discardableResult
    public func applyScenePreset(_ id: UUID) -> ScenePreset? {
        guard let preset = scenePresets.first(where: { $0.id == id }) else { return nil }
        activeScenePresetID = id
        if let sel = preset.selection {
            replaceSelection(sel)
        } else {
            scheduleSave()
        }
        return preset
    }

    public func clearActiveScenePreset() {
        activeScenePresetID = nil
        scheduleSave()
    }

    /// Moves the scene file to the Trash; the returned deletion moves it back.
    public func deleteScenePreset(_ id: UUID) -> UndoableDeletion? {
        guard let removed = scenePresets.first(where: { $0.id == id }) else { return nil }
        let moved = try? presetFolder.trash(id)
        scenePresets.removeAll { $0.id == id }
        let wasActive = activeScenePresetID == id
        if wasActive { activeScenePresetID = nil }
        scheduleSave()
        return UndoableDeletion(message: L10n.t("已把场景「\(removed.name)」移到废纸篓", "Moved scene \"\(removed.name)\" to the Trash", language())) { [weak self] in
            guard let self else { return false }
            if let moved, (try? UserLibrary.restore(from: moved.trashed, to: moved.original)) != nil {
                self.reloadScenePresets()
            } else {
                self.writePreset(removed)
            }
            if wasActive { self.activeScenePresetID = id }
            self.scheduleSave()
            return true
        }
    }

    @discardableResult
    public func importScenePreset(from url: URL) throws -> ScenePreset {
        let data = try Data(contentsOf: url)
        var preset: ScenePreset
        if let decoded = try? LibraryFolder<ScenePreset>.decoder.decode(ScenePreset.self, from: data) {
            preset = decoded
        } else if let text = String(data: data, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preset = ScenePreset(name: url.deletingPathExtension().lastPathComponent, sessionTerms: text)
        } else {
            throw NSError(domain: "ScenePreset", code: 1, userInfo: [NSLocalizedDescriptionKey: url.lastPathComponent])
        }
        if scenePresets.contains(where: { $0.id == preset.id }) { preset = preset.withNewID() }
        preset.name = uniquePresetName(preset.name)
        writePreset(preset)
        return preset
    }

    public func exportScenePreset(_ id: UUID, to url: URL) throws {
        guard let preset = scenePresets.first(where: { $0.id == id }) else { return }
        try LibraryFolder<ScenePreset>.encoder.encode(preset).write(to: url, options: .atomic)
    }

    // MARK: - Library files changed in Finder

    /// Re-reads scene presets, own tables and learned corrections if their files changed outside the app.
    @discardableResult
    public func reloadLibraryIfChanged() -> Bool {
        var changed = false
        if presetFolder.hasChangedOnDisk() {
            reloadScenePresets()
            changed = true
        }
        if glossaryStore?.reloadIfChanged() == true { changed = true }
        if LibraryFolder<ScenePreset>.signature(of: learnedFileURL) != learnedSignature {
            loadLearnedFile()
            changed = true
        }
        if changed { ensureFresh() }
        return changed
    }

    // MARK: - Front / rear allocation

    public func allocation(
        for spec: TermInjectionSpec,
        scope: LexiconScope,
        sessionTerms: [String] = [],
        contextText: String? = nil,
        tiers: Set<LexiconTier> = Set(LexiconTier.allCases)
    ) -> LexiconAllocation {
        let selected = selectedEntries(scope: scope)
        var hitIDs = Set<String>()
        if let contextText, !contextText.isEmpty {
            let hits = matcher(scope: scope).matchedEntries(in: contextText)
            hitIDs = Set(hits.map(\.id))
            logHits(hits, source: spec.displayName)
        }
        return LexiconAllocator.allocate(
            spec: spec,
            selected: selected,
            sessionTerms: sessionTerms,
            pinned: selection.pinned,
            contextHitIDs: hitIDs,
            stats: stats,
            sessionShare: sessionShare,
            tiers: tiers
        )
    }

    /// Static allocation for the budget bar (cached per revision and model).
    public func previewAllocation(for spec: TermInjectionSpec, scope: LexiconScope, sessionTerms: [String] = []) -> LexiconAllocation {
        cached("alloc.\(scope.rawValue).\(spec.channel.rawValue).\(spec.modelID).\(sessionTerms.joined(separator: ","))") {
            Box(self.allocation(for: spec, scope: scope, sessionTerms: sessionTerms))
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

    /// Whisper `--prompt`: 本次专属词 first, then pinned and top-scored selected terms (≤180 tokens).
    /// `essentialsOnly` keeps just 本次专属词 and pinned terms — used when re-transcribing a few lines,
    /// where unrelated domain words only push Whisper toward wrong guesses.
    public func whisperPrompt(sessionHotwords: String, language: SubtitleLanguage, modelID: String, essentialsOnly: Bool = false) -> String {
        let session = SubtitleTermProcessor.parseCustomHotwords(sessionHotwords).map(\.canonical)
        let tiers: Set<LexiconTier> = essentialsOnly ? [.session, .pinned] : Set(LexiconTier.allCases)
        let alloc = allocation(for: .whisper(modelID: modelID), scope: .subtitle, sessionTerms: session, tiers: tiers)
        return LexiconAllocator.whisperPrompt(terms: alloc.frontTerms, language: language, budget: alloc.capacity)
    }

    /// Entries for the subtitle phonetic corrector: every selected subtitle term (front and rear),
    /// with learned variants folded into aliases.
    public func subtitleCorrectionEntries() -> [TermPackEntry] {
        selectedEntries(scope: .subtitle).map { entry in
            let learnedVariants = stats[entry.statsKey]?.learnedVariants ?? []
            var seen = Set<String>()
            let aliases = (entry.variants + learnedVariants).filter { seen.insert($0).inserted }
            return TermPackEntry(term: entry.term, aliases: aliases, weight: max(1, entry.freq))
        }
    }

    /// Apple Vision `customWords`. With `contextText` (a fast first pass), terms that appear in it and
    /// terms from the subtree it hit most are ranked first ("domain-adaptive customWords").
    public func visionCustomWords(contextText: String? = nil) -> [String] {
        var contextIDs = Set<String>()
        if let contextText, !contextText.isEmpty {
            let hits = matcher(scope: .ocr).matchedEntries(in: contextText)
            logHits(hits, source: "Apple Vision")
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
            stats: stats,
            sessionShare: sessionShare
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
            LexiconGlyphCorrector(entries: selected, learnedVariants: self.stats.mapValues(\.learnedVariants), blocked: self.blockedCorrections)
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

    // MARK: - Hit and correction logs

    private func logHits(_ hits: [LexiconEntry], source: String) {
        guard !hits.isEmpty else { return }
        let now = Date()
        let records = hits.prefix(60).map { LexiconHitRecord(entryID: $0.id, term: $0.term, source: source, date: now) }
        recentHits.insert(contentsOf: records, at: 0)
        if recentHits.count > 300 { recentHits.removeLast(recentHits.count - 300) }
    }

    /// Records corrections a pipeline applied (shown in the 后置纠错 layer).
    public func recordCorrections(_ corrections: [LexiconCorrection], source: String) {
        guard !corrections.isEmpty else { return }
        let now = Date()
        recentCorrections.insert(contentsOf: corrections.map {
            LexiconCorrectionRecord(original: $0.original, replacement: $0.replacement, source: source, date: now)
        }, at: 0)
        if recentCorrections.count > 300 { recentCorrections.removeLast(recentCorrections.count - 300) }
        recordHits(entryIDs: corrections.map(\.entryID))
    }

    /// "Never change A into B again": drops a learned variant, or blocks the pair for the glyph corrector.
    public func blockCorrection(original: String, replacement: String) {
        let key = replacement.lowercased()
        if var stat = stats[key], stat.learnedVariants.contains(original) {
            stat.learnedVariants.removeAll { $0 == original }
            stats[key] = stat
            if let idx = learnedCorrections.firstIndex(where: { $0.id == key }) {
                learnedCorrections[idx].wrong.removeAll { $0 == original }
            }
            saveLearnedFile()
        }
        blockedCorrections.insert(LexiconGlyphCorrector.blockKey(original, replacement))
        recentCorrections.removeAll { $0.original == original && $0.replacement == replacement }
        revision += 1
        scheduleSave()
    }

    public func unblockCorrection(_ key: String) {
        blockedCorrections.remove(key)
        revision += 1
        scheduleSave()
    }

    // MARK: - Feedback loop (design 4.3)

    public var learnedFileURL: URL { libraryURL.appendingPathComponent(UserLibrary.learnedFileName) }

    /// Records a user correction `wrong → right`. If `right` is a known term its learned variants and
    /// counters grow; otherwise a new entry is created under 我的词库 › 学到的纠错 and selected.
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
        blockedCorrections.remove(LexiconGlyphCorrector.blockKey(w, r))

        let existing = tree.entries.first(where: { $0.statsKey == key && $0.path != [Self.userRootKey, "learned"] })
        if let idx = learnedCorrections.firstIndex(where: { $0.id == key }) {
            if !w.isEmpty && !learnedCorrections[idx].wrong.contains(w) { learnedCorrections[idx].wrong.append(w) }
            learnedCorrections[idx].updatedAt = Date()
        } else {
            learnedCorrections.insert(LearnedCorrection(right: r, wrong: w.isEmpty ? [] : [w], isNewTerm: existing == nil), at: 0)
        }
        rebuildLearnedEntries()
        saveLearnedFile()

        if let existing {
            if !selection.isSelected(existing) { selection.setEntry(existing, selected: true) }
            revision += 1
            scheduleSave()
            return existing
        }
        ensureFresh()
        guard let entry = learned.first(where: { $0.statsKey == key }) else { return nil }
        selection.setEntry(entry, selected: true)
        revision += 1
        scheduleSave()
        return entry
    }

    /// Edits one learned row (right spelling and its wrong spellings).
    public func updateLearned(_ id: String, right: String, wrong: [String]) {
        guard let idx = learnedCorrections.firstIndex(where: { $0.id == id }) else { return }
        let newRight = right.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newRight.isEmpty else { return }
        let cleanWrong = Array(NSOrderedSet(array: wrong.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && $0 != newRight })) as? [String] ?? []
        let old = learnedCorrections[idx]
        stats[old.id]?.learnedVariants = []
        var row = old
        row.right = newRight
        row.wrong = cleanWrong
        row.updatedAt = Date()
        learnedCorrections[idx] = row
        var stat = stats[row.id] ?? LexiconPersonalStats()
        stat.learnedVariants = cleanWrong
        stats[row.id] = stat
        rebuildLearnedEntries()
        saveLearnedFile()
        ensureFresh()
        revision += 1
        scheduleSave()
    }

    /// Forgets a learned row; the returned deletion restores it.
    public func deleteLearned(_ ids: Set<String>) -> UndoableDeletion? {
        let removed = learnedCorrections.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return nil }
        let removedStats = removed.map { ($0.id, stats[$0.id]) }
        for row in removed {
            stats[row.id]?.learnedVariants = []
            let entryID = "\(Self.learnedKey)#\(row.right)"
            selection.entryRules.removeValue(forKey: entryID)
            selection.pinned.remove(entryID)
        }
        learnedCorrections.removeAll { ids.contains($0.id) }
        rebuildLearnedEntries()
        saveLearnedFile()
        ensureFresh()
        revision += 1
        scheduleSave()
        let message = removed.count == 1
            ? L10n.t("已删除学到的纠错「\(removed[0].right)」", "Deleted learned \"\(removed[0].right)\"", language())
            : L10n.t("已删除 \(removed.count) 条学到的纠错", "Deleted \(removed.count) learned corrections", language())
        return UndoableDeletion(message: message) { [weak self] in
            guard let self else { return false }
            for row in removed where !self.learnedCorrections.contains(where: { $0.id == row.id }) {
                self.learnedCorrections.append(row)
            }
            for (key, stat) in removedStats { self.stats[key] = stat }
            for row in removed where row.isNewTerm {
                self.selection.entryRules["\(Self.learnedKey)#\(row.right)"] = true
            }
            self.rebuildLearnedEntries()
            self.saveLearnedFile()
            self.ensureFresh()
            self.revision += 1
            self.scheduleSave()
            return true
        }
    }

    /// Kept for the lexicon tree's per-entry remove button.
    public func removeLearned(_ entry: LexiconEntry) {
        _ = deleteLearned([entry.statsKey])
    }

    public func exportLearned(to url: URL) throws {
        try LibraryFolder<ScenePreset>.encoder.encode(learnedCorrections).write(to: url, options: .atomic)
    }

    private func rebuildLearnedEntries() {
        learned = learnedCorrections.filter(\.isNewTerm).map { row in
            LexiconEntry(
                id: "\(Self.learnedKey)#\(row.right)",
                term: row.right,
                variants: row.wrong,
                path: [Self.userRootKey, "learned"],
                weight: 0.9
            )
        }
    }

    private func loadLearnedFile() {
        let url = learnedFileURL
        guard let data = try? Data(contentsOf: url),
              let rows = try? LibraryFolder<ScenePreset>.decoder.decode([LearnedCorrection].self, from: data) else {
            learnedSignature = LibraryFolder<ScenePreset>.signature(of: url)
            return
        }
        // Variants come from the file (the user may have edited it in Finder).
        for row in learnedCorrections where !rows.contains(where: { $0.id == row.id }) {
            stats[row.id]?.learnedVariants = []
        }
        learnedCorrections = rows
        for row in rows {
            var stat = stats[row.id] ?? LexiconPersonalStats()
            stat.learnedVariants = row.wrong
            stats[row.id] = stat
        }
        rebuildLearnedEntries()
        learnedSignature = LibraryFolder<ScenePreset>.signature(of: url)
    }

    private func saveLearnedFile() {
        do {
            try FileManager.default.createDirectory(at: libraryURL, withIntermediateDirectories: true)
            try LibraryFolder<ScenePreset>.encoder.encode(learnedCorrections).write(to: learnedFileURL, options: .atomic)
            learnedSignature = LibraryFolder<ScenePreset>.signature(of: learnedFileURL)
        } catch {
            // Non-fatal persistence failure.
        }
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
        stats = decoded.stats
        activeScenePresetID = decoded.activeScenePresetID
        sessionShare = decoded.sessionShare ?? 0.4
        termnessThreshold = decoded.termnessThreshold ?? LexiconTermness.defaultThreshold
        blockedCorrections = Set(decoded.blockedCorrections ?? [])
        termDefaultsApplied = Set(decoded.termDefaultsApplied ?? [])

        // Legacy: presets and learned terms used to live inside this file.
        var migrated = false
        if let legacyPresets = decoded.presets, !legacyPresets.isEmpty {
            _ = presetFolder.loadAll()
            for preset in legacyPresets { _ = try? presetFolder.write(preset) }
            migrated = true
        }
        if let legacyLearned = decoded.learned, !legacyLearned.isEmpty, !FileManager.default.fileExists(atPath: learnedFileURL.path) {
            learnedCorrections = legacyLearned.map { LearnedCorrection(right: $0.term, wrong: $0.variants, isNewTerm: true) }
            // Learned variants of existing terms were only in stats.
            for (key, stat) in decoded.stats where !stat.learnedVariants.isEmpty && !learnedCorrections.contains(where: { $0.id == key }) {
                learnedCorrections.append(LearnedCorrection(right: key, wrong: stat.learnedVariants, isNewTerm: false))
            }
            saveLearnedFile()
            migrated = true
        }
        if migrated { scheduleSave() }
    }

    /// Converts the old 本次专属词 quick presets kept in UserDefaults into scene preset files (once).
    public func migrateLegacyQuickPresets(from defaults: UserDefaults) {
        let key = "localocr.subtitleTermQuickPresets"
        guard let data = defaults.data(forKey: key) else { return }
        struct Legacy: Codable { var id: UUID; var name: String; var terms: String }
        if let decoded = try? JSONDecoder().decode([Legacy].self, from: data) {
            for item in decoded where !scenePresets.contains(where: { $0.id == item.id }) {
                writePreset(ScenePreset(id: item.id, name: uniquePresetName(item.name), sessionTerms: item.terms))
            }
        }
        defaults.removeObject(forKey: key)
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
        let payload = PersistedState(
            selection: selection,
            stats: stats,
            activeScenePresetID: activeScenePresetID,
            sessionShare: sessionShare,
            termnessThreshold: termnessThreshold,
            blockedCorrections: blockedCorrections.sorted(),
            termDefaultsApplied: termDefaultsApplied.sorted(),
            presets: nil,
            learned: nil
        )
        do {
            try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(payload)
            try data.write(to: stateURL, options: .atomic)
        } catch {
            // Non-fatal persistence failure.
        }
    }
}
