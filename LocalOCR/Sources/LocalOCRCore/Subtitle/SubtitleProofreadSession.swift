import Foundation
import Observation

/// State of one proofreading session in the subtitle editor.
///
/// Flow: the user edits a cue → after a short pause the edit is committed and turned into a
/// (wrong → right) pair → every similar spelling in the transcript is listed → the user ticks which
/// ones to replace (and whether to remember them in the domain lexicon), or re-recognises those cues
/// with the corrected term in the Whisper prompt.
@MainActor
@Observable
public final class SubtitleProofreadSession {
    public private(set) var document: SubtitleEditDocument?
    /// Editable text per cue (bound to the text fields).
    public var drafts: [String] = []

    public private(set) var pendingPair: SubtitleEditPair?
    public var pairWrongDraft = ""
    public var pairRightDraft = ""
    public private(set) var candidates: [SubtitleFixCandidate] = []
    public var checked: Set<String> = []
    public var learnToLexicon = true

    public var searchText = ""
    /// Re-recognition results waiting for the user: shown next to the current text, never applied by themselves.
    public private(set) var suggestions: [SubtitleRetranscribeSuggestion] = []
    public var statusMessage: String?
    public private(set) var isRetranscribing = false
    public private(set) var retranscribeDone = 0
    public private(set) var retranscribeTotal = 0
    public private(set) var undoDepth = 0

    /// Cue texts as last opened or saved; "dirty" means the document differs from this.
    private var savedTexts: [String] = []
    @ObservationIgnored private var undoStack: [[SubtitleCue]] = []
    @ObservationIgnored private var editBase: [Int: String] = [:]
    @ObservationIgnored private var debounceTasks: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored public var commitDelay: Duration = .milliseconds(900)

    public init() {}

    public var hasDocument: Bool { document != nil }
    /// Unsaved changes (an undo back to the saved state makes this false again).
    public var isDirty: Bool {
        guard let document else { return false }
        return document.cues.map(\.text) != savedTexts
    }
    public var canUndo: Bool { undoDepth > 0 }
    public var checkedCount: Int { candidates.filter { checked.contains($0.id) }.count }

    public var visibleIndices: [Int] {
        guard let doc = document else { return [] }
        let q = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return Array(doc.cues.indices) }
        return doc.cues.indices.filter { drafts.indices.contains($0) && drafts[$0].lowercased().contains(q) }
    }

    // MARK: Opening

    public func open(_ doc: SubtitleEditDocument) {
        for t in debounceTasks.values { t.cancel() }
        debounceTasks = [:]
        document = doc
        drafts = doc.cues.map(\.text)
        undoStack = []
        undoDepth = 0
        editBase = [:]
        savedTexts = doc.cues.map(\.text)
        suggestions = []
        dismissPair()
        statusMessage = nil
    }

    // MARK: Editing

    /// Call on every keystroke; the edit is committed once typing pauses.
    public func draftChanged(_ index: Int) {
        guard let doc = document, doc.cues.indices.contains(index) else { return }
        if editBase[index] == nil { editBase[index] = doc.cues[index].text }
        debounceTasks[index]?.cancel()
        let delay = commitDelay
        debounceTasks[index] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.commit(index)
        }
    }

    /// Commits the draft of one cue now (Enter, or after the typing pause).
    public func commit(_ index: Int) {
        debounceTasks[index]?.cancel()
        debounceTasks[index] = nil
        guard var doc = document, doc.cues.indices.contains(index), drafts.indices.contains(index) else { return }
        let newText = drafts[index]
        let current = doc.cues[index].text
        guard newText != current else { return }
        pushUndo(doc.cues)
        let cue = doc.cues[index]
        doc.cues[index] = SubtitleCue(index: cue.index, timing: cue.timing, text: newText)
        document = doc

        let base = editBase[index] ?? current
        if let pair = SubtitleEditDiff.pair(old: base, new: newText) {
            pendingPair = pair
            pairWrongDraft = pair.wrong
            pairRightDraft = pair.right
            rescan()
        }
    }

    /// Re-runs the search with the (possibly hand-adjusted) wrong/right fields.
    public func rescan() {
        guard let doc = document else { return }
        let wrong = pairWrongDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = pairRightDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !right.isEmpty else {
            candidates = []
            checked = []
            return
        }
        pendingPair = SubtitleEditPair(wrong: wrong, right: right)
        candidates = SubtitleSimilarFinder.find(SubtitleEditPair(wrong: wrong, right: right), in: doc.cues)
        checked = Set(candidates.filter(\.checkedByDefault).map(\.id))
    }

    public func toggle(_ candidate: SubtitleFixCandidate) {
        if checked.contains(candidate.id) { checked.remove(candidate.id) } else { checked.insert(candidate.id) }
    }

    public func dismissPair() {
        pendingPair = nil
        pairWrongDraft = ""
        pairRightDraft = ""
        candidates = []
        checked = []
        editBase = [:]
    }

    /// Replaces every ticked candidate. `learn(wrong, right)` records each wrong spelling in the lexicon.
    @discardableResult
    public func applyChecked(learn: ((String, String) -> Void)? = nil) -> Int {
        guard var doc = document, let pair = pendingPair else { return 0 }
        let chosen = candidates.filter { checked.contains($0.id) }
        if !chosen.isEmpty {
            pushUndo(doc.cues)
            doc.cues = SubtitleSimilarFinder.apply(chosen, to: doc.cues)
            document = doc
            drafts = doc.cues.map(\.text)
        }
        var learned = 0
        if learnToLexicon, let learn {
            var wrongs = Set(chosen.map(\.original))
            if !pair.wrong.isEmpty { wrongs.insert(pair.wrong) }
            for w in wrongs.sorted() where w != pair.right {
                learn(w, pair.right)
                learned += 1
            }
        }
        statusMessage = learned > 0
            ? "已把 \(chosen.count) 处改成「\(pair.right)」，并把 \(learned) 种错写法记进领域词库"
            : "已把 \(chosen.count) 处改成「\(pair.right)」"
        dismissPair()
        return chosen.count
    }

    /// Re-recognises the cues of the ticked candidates with the corrected term in the prompt.
    /// `run(mediaURL, ranges, terms)` returns one text per range. Results become suggestions the
    /// user accepts line by line (or all at once); nothing is overwritten automatically.
    public func retranscribeChecked(
        run: @escaping (URL, [(start: Double, end: Double)], [String]) async throws -> [String]
    ) async {
        guard let doc = document, let media = doc.mediaURL, let pair = pendingPair, !isRetranscribing else { return }
        let cueIndices = Array(Set(candidates.filter { checked.contains($0.id) }.map(\.cueIndex))).sorted()
        let ranges = cueIndices.compactMap { SubtitleTiming.parse(doc.cues[$0].timing) }
        guard !cueIndices.isEmpty, ranges.count == cueIndices.count else {
            statusMessage = "没有可重新识别的片段"
            return
        }
        isRetranscribing = true
        retranscribeDone = 0
        retranscribeTotal = ranges.count
        defer { isRetranscribing = false }
        do {
            let texts = try await run(media, ranges, [pair.right])
            guard let current = document else { return }
            var fresh: [SubtitleRetranscribeSuggestion] = []
            for (ci, text) in zip(cueIndices, texts) where current.cues.indices.contains(ci) {
                let proposed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !proposed.isEmpty, proposed != current.cues[ci].text else { continue }
                fresh.append(SubtitleRetranscribeSuggestion(
                    cueIndex: ci,
                    timing: current.cues[ci].timing,
                    original: current.cues[ci].text,
                    proposed: proposed,
                    containsTerm: proposed.localizedCaseInsensitiveContains(pair.right)
                ))
            }
            suggestions.removeAll { s in fresh.contains { $0.cueIndex == s.cueIndex } }
            suggestions.append(contentsOf: fresh)
            suggestions.sort { $0.cueIndex < $1.cueIndex }
            retranscribeDone = ranges.count
            let good = fresh.filter(\.containsTerm).count
            statusMessage = fresh.isEmpty
                ? "重新识别了 \(ranges.count) 段，结果和现在一样"
                : "重新识别了 \(ranges.count) 段：\(fresh.count) 段有新写法（其中 \(good) 段识别出了「\(pair.right)」），请在下面逐条对比后采用"
        } catch {
            statusMessage = "重新识别失败：\(error.localizedDescription)"
        }
    }

    /// Takes one re-recognition suggestion into the document (undoable).
    public func acceptSuggestion(_ id: UUID) {
        guard let suggestion = suggestions.first(where: { $0.id == id }) else { return }
        acceptSuggestions([suggestion])
    }

    /// Takes every waiting suggestion (or only those that contain the corrected term).
    public func acceptAllSuggestions(onlyWithTerm: Bool = false) {
        acceptSuggestions(onlyWithTerm ? suggestions.filter(\.containsTerm) : suggestions)
    }

    public func discardSuggestion(_ id: UUID) {
        suggestions.removeAll { $0.id == id }
    }

    public func discardAllSuggestions() {
        suggestions = []
    }

    private func acceptSuggestions(_ chosen: [SubtitleRetranscribeSuggestion]) {
        guard var doc = document, !chosen.isEmpty else { return }
        pushUndo(doc.cues)
        for suggestion in chosen where doc.cues.indices.contains(suggestion.cueIndex) {
            let cue = doc.cues[suggestion.cueIndex]
            doc.cues[suggestion.cueIndex] = SubtitleCue(index: cue.index, timing: cue.timing, text: suggestion.proposed)
        }
        document = doc
        drafts = doc.cues.map(\.text)
        let ids = Set(chosen.map(\.id))
        suggestions.removeAll { ids.contains($0.id) }
        statusMessage = "已采用 \(chosen.count) 段新的识别结果"
        if pendingPair != nil { rescan() }
    }

    public func setRetranscribeProgress(done: Int, total: Int) {
        retranscribeDone = done
        retranscribeTotal = total
    }

    public func undo() {
        guard var doc = document, let previous = undoStack.popLast() else { return }
        undoDepth = undoStack.count
        doc.cues = previous
        document = doc
        drafts = previous.map(\.text)
        dismissPair()
        statusMessage = "已撤销"
    }

    /// Drops every unsaved edit (the window was closed with "Don't Save").
    public func revertToSaved() {
        guard var doc = document, savedTexts.count == doc.cues.count else { return }
        for i in doc.cues.indices {
            let cue = doc.cues[i]
            doc.cues[i] = SubtitleCue(index: cue.index, timing: cue.timing, text: savedTexts[i])
        }
        open(doc)
    }

    @discardableResult
    public func save() throws -> [URL] {
        for i in Array(debounceTasks.keys) { commit(i) }
        guard let doc = document else { return [] }
        let written = try doc.save()
        savedTexts = doc.cues.map(\.text)
        statusMessage = "已保存 \(written.count) 个文件"
        return written
    }

    private func pushUndo(_ cues: [SubtitleCue]) {
        undoStack.append(cues)
        if undoStack.count > 50 { undoStack.removeFirst() }
        undoDepth = undoStack.count
    }
}

/// One re-recognised cue waiting for the user's decision.
public struct SubtitleRetranscribeSuggestion: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let cueIndex: Int
    public let timing: String
    public let original: String
    public let proposed: String
    /// Whether the new text contains the corrected word.
    public let containsTerm: Bool
}
