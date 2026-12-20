import AppKit
import SwiftUI

// MARK: - Palette

/// Soft colors for the lexicon UI, taken from the accents of the author's site
/// (slate #6b7c93, ochre #b3873f, lavender-grey and sand tones), with dark-mode pairs.
public enum LexiconPalette {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return rgb(isDark ? dark : light)
        })
    }

    static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    public static let slate = dynamic(0x6B7C93, 0x93A6BD)
    public static let ochre = dynamic(0xB3873F, 0xD9AA5F)
    public static let lavender = dynamic(0x8C85A6, 0xADA6C6)
    public static let sand = dynamic(0xA8997C, 0xC7B797)
    public static let terracotta = dynamic(0xB0694A, 0xD48D6C)
    /// Empty part of a bar: visible on both the window and the card backgrounds.
    public static let track = Color.primary.opacity(0.10)

    public static func tier(_ tier: LexiconTier) -> Color {
        switch tier {
        case .session: slate
        case .pinned: ochre
        case .contextHit: lavender
        case .scored: sand
        }
    }

    /// Plain names for the default view (no ①–⑥ numbering).
    public static func plainTitle(_ tier: LexiconTier, _ lang: AppLanguage) -> String {
        switch tier {
        case .session: L10n.t("这次用的词", "Terms for this job", lang)
        case .pinned: L10n.t("一直要用的词", "Always-on terms", lang)
        case .contextHit: L10n.t("自动挑的相关词", "Related terms picked live", lang)
        case .scored: L10n.t("勾选的领域词", "Checked domain terms", lang)
        }
    }
}

// MARK: - Budget per model

/// How much of one model's prompt the session terms take.
public struct SessionBudgetLine: Identifiable, Sendable {
    public let id: String
    public let label: String
    public let spec: TermInjectionSpec
    /// Room session terms may take before borrowing what other layers leave free.
    public let shareLimit: Int
    public let sessionUsed: Int
    /// Session terms that did not make it into the prompt.
    public let dropped: [String]

    public var takesPrompt: Bool { spec.capacity > 0 && !spec.isPerSegment }
}

@MainActor
public enum SessionBudget {
    /// Budget lines for the models in `specs`, using the real selection when a lexicon is given.
    public static func lines(
        terms: [String],
        specs: [(id: String, label: String, spec: TermInjectionSpec)],
        lexiconStore: LexiconStore?
    ) -> [SessionBudgetLine] {
        let share = lexiconStore?.sessionShare ?? 0.4
        return specs.map { item in
            let alloc: LexiconAllocation
            if let lexiconStore {
                alloc = lexiconStore.previewAllocation(for: item.spec, scope: LexiconStore.scope(for: item.spec), sessionTerms: terms)
            } else {
                alloc = LexiconAllocator.allocate(spec: item.spec, selected: [], sessionTerms: terms, sessionShare: share)
            }
            let fitted = Set(alloc.terms(in: .session).map { $0.lowercased() })
            let takesPrompt = item.spec.capacity > 0 && !item.spec.isPerSegment
            return SessionBudgetLine(
                id: item.id,
                label: item.label,
                spec: item.spec,
                shareLimit: max(1, Int((Double(item.spec.capacity) * min(1, max(0.05, share))).rounded(.down))),
                sessionUsed: alloc.usageByTier[.session] ?? 0,
                dropped: takesPrompt ? terms.filter { !fitted.contains($0.lowercased()) } : []
            )
        }
    }

    public static func defaultSpecs(settings: AppSettings) -> [(id: String, label: String, spec: TermInjectionSpec)] {
        let lang = settings.appLanguage
        return [
            ("whisper", L10n.t("字幕与会议转写", "Subtitles & meetings", lang), .whisper(modelID: settings.subtitleModel)),
            ("vision", L10n.t("截图 OCR", "Screenshot OCR", lang), .appleVision),
            ("vlm", L10n.t("文档精识别", "Document OCR", lang), .vlm(modelID: settings.selectedVLMModel)),
            ("translation", L10n.t("翻译", "Translation", lang), .translation(engineKey: settings.translationEngine.backendKey, modelID: settings.selectedTranslationModel)),
        ]
    }

    public static func unitLabel(_ unit: TermBudgetUnit, _ lang: AppLanguage) -> String {
        switch unit {
        case .tokens, .tokensPerSegment: "token"
        case .entries, .entriesPerSegment: L10n.t("个词", "terms", lang)
        }
    }
}

// MARK: - Editor state

@MainActor
@Observable
public final class SessionTermsEditorState {
    public var draft: String = ""
    public var editingIndex: Int?
    public var editingText: String = ""
    public var wrongDraft: String = ""
    public var rightDraft: String = ""
    public var showPopover = false
    public var showAllBudgets = false

    public init() {}
}

// MARK: - Editor

/// 「这次用的词」: one chip per term, any common separator works, corrections in their own column,
/// and a live count of how much of each model's prompt the terms take.
public struct SessionTermsEditor: View {
    public enum Style { case full, compact }

    @Binding var text: String
    let state: SessionTermsEditorState
    let settings: AppSettings
    let lexiconStore: LexiconStore?
    let style: Style
    let disabled: Bool

    public init(
        text: Binding<String>,
        state: SessionTermsEditorState,
        settings: AppSettings,
        lexiconStore: LexiconStore?,
        style: Style = .full,
        disabled: Bool = false
    ) {
        self._text = text
        self.state = state
        self.settings = settings
        self.lexiconStore = lexiconStore
        self.style = style
        self.disabled = disabled
    }

    var lang: AppLanguage { settings.appLanguage }
    func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var items: [SessionTermItem] { SessionTermsCodec.parse(text) }
    var plainTerms: [String] { items.compactMap { if case .term(let t) = $0 { t } else { nil } } }
    var corrections: [(wrong: String, right: String)] {
        items.compactMap { if case .correction(let w, let r) = $0 { (w, r) } else { nil } }
    }

    var budgetLines: [SessionBudgetLine] {
        SessionBudget.lines(terms: SessionTermsCodec.canonicalTerms(text), specs: SessionBudget.defaultSpecs(settings: settings), lexiconStore: lexiconStore)
    }

    public var body: some View {
        switch style {
        case .full: fullEditor
        case .compact: compactButton
        }
    }

    // MARK: Compact (subtitle window, meeting recorder)

    private var compactButton: some View {
        let terms = SessionTermsCodec.canonicalTerms(text)
        let primary = budgetLines.first { $0.takesPrompt }
        let over = !(primary?.dropped.isEmpty ?? true)
        return Button {
            state.showPopover.toggle()
        } label: {
            HStack(spacing: 6) {
                if terms.isEmpty {
                    Text(t("添加这次会出现的人名、产品名…", "Add names, products for this job…"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(terms.prefix(4).enumerated()), id: \.offset) { _, term in
                        chipLabel(term, dashed: false)
                    }
                    if terms.count > 4 {
                        Text("+\(terms.count - 4)").foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                if let primary {
                    Text("\(primary.sessionUsed)/\(primary.spec.capacity)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(over ? LexiconPalette.terracotta : Color.secondary)
                }
                Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
            }
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(over ? LexiconPalette.terracotta.opacity(0.7) : Color.primary.opacity(0.10)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(primary.map { t("这次用的词：\(terms.count) 个，\($0.label)约用 \($0.sessionUsed)/\($0.spec.capacity) \(SessionBudget.unitLabel($0.spec.unit, lang))", "\(terms.count) terms; \($0.label) ≈ \($0.sessionUsed)/\($0.spec.capacity)") } ?? "")
        .popover(isPresented: Binding(get: { state.showPopover }, set: { state.showPopover = $0 }), arrowEdge: .bottom) {
            ScrollView {
                fullEditor.padding(14)
            }
            .frame(width: 480)
            .frame(minHeight: 260, maxHeight: 560)
        }
    }

    // MARK: Full

    private var fullEditor: some View {
        let lines = budgetLines
        let whisperDropped = Set((lines.first { $0.id == "whisper" }?.dropped ?? []).map { $0.lowercased() })
        return VStack(alignment: .leading, spacing: 10) {
            Text(t("输入这次会出现的人名、产品名、缩写，每个词一块。", "Type the names, products and acronyms of this job, one chip per term."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            chipField(dropped: whisperDropped)

            if !state.draft.trimmingCharacters(in: .whitespaces).isEmpty {
                let pending = SessionTermsCodec.parse(state.draft)
                Text(t("按回车添加 \(pending.count) 个：", "Press Return to add \(pending.count): ") + pending.map { item in
                    if case .correction(let w, let r) = item { return "\(w) → \(r)" }
                    return item.canonical
                }.joined(separator: " · "))
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Text(t("逗号、顿号、斜杠、分号、换行都可以分开词（中英文标点都行）；中文之间的空格也算。英文短语里的空格不会被拆开。", "Commas, slashes, semicolons and new lines split terms; a space splits only next to Chinese/Japanese text."))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            correctionsBlock

            budgetBlock(lines)
        }
        .disabled(disabled)
    }

    private func chipLabel(_ term: String, dashed: Bool) -> some View {
        Text(term)
            .font(.caption)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(dashed ? Color.clear : LexiconPalette.slate.opacity(0.16), in: Capsule())
            .overlay(
                Capsule().stroke(dashed ? LexiconPalette.terracotta : Color.clear, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            )
    }

    private func chipField(dropped: Set<String>) -> some View {
        let terms = plainTerms
        return WrappingFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
            ForEach(Array(terms.enumerated()), id: \.offset) { index, term in
                if state.editingIndex == index {
                    TextField("", text: Binding(get: { state.editingText }, set: { state.editingText = $0 }))
                        .textFieldStyle(.plain)
                        .font(.caption)
                        .frame(width: max(60, CGFloat(state.editingText.count) * 13 + 16))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .onSubmit { finishEditing(index) }
                        .onExitCommand { state.editingIndex = nil }
                } else {
                    chip(term, index: index, isDropped: dropped.contains(term.lowercased()))
                }
            }
            TextField(
                terms.isEmpty ? t("例如：温开杰、LocalOCR、房颤", "e.g. Jane Doe, LocalOCR") : t("继续输入…", "Add more…"),
                text: Binding(get: { state.draft }, set: { draftChanged($0) })
            )
            .textFieldStyle(.plain)
            .font(.caption)
            .frame(minWidth: 140)
            .padding(.vertical, 3)
            .onSubmit { commitDraft() }
            .onKeyPress(.delete) {
                guard state.draft.isEmpty, !terms.isEmpty else { return .ignored }
                removeTerm(at: terms.count - 1)
                return .handled
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.primary.opacity(0.10)))
    }

    private func chip(_ term: String, index: Int, isDropped: Bool) -> some View {
        HStack(spacing: 3) {
            Text(term)
                .font(.caption)
                .strikethrough(false)
                .foregroundStyle(isDropped ? Color.secondary : Color.primary)
            Button {
                removeTerm(at: index)
            } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(t("删除", "Remove"))
        }
        .padding(.leading, 7)
        .padding(.trailing, 5)
        .padding(.vertical, 3)
        .background(isDropped ? Color.clear : LexiconPalette.slate.opacity(0.16), in: Capsule())
        .overlay(Capsule().stroke(isDropped ? LexiconPalette.terracotta : Color.clear, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        .contentShape(Capsule())
        .onTapGesture {
            state.editingText = term
            state.editingIndex = index
        }
        .draggable(String(index))
        .dropDestination(for: String.self) { dropped, _ in
            guard let from = dropped.first.flatMap(Int.init) else { return false }
            moveTerm(from: from, to: index)
            return true
        }
        .help(isDropped
            ? t("这个词放不进字幕转写的提示（名额满了），只用于识别后的自动纠错。点一下可以修改，拖动可以排序，越靠前越先放。", "Does not fit the transcription prompt; used for correction only. Click to edit, drag to reorder.")
            : t("点一下修改，拖动调整顺序（越靠前越先放进提示）", "Click to edit, drag to reorder (earlier = higher priority)"))
    }

    // MARK: Corrections

    private var correctionsBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t("纠错：总是被认错的词", "Corrections: words that keep coming out wrong"))
                .font(.caption.weight(.semibold))
            ForEach(Array(corrections.enumerated()), id: \.offset) { index, pair in
                HStack(spacing: 6) {
                    TextField("", text: Binding(get: { pair.wrong }, set: { updateCorrection(index, wrong: $0, right: pair.right) }))
                        .textFieldStyle(.roundedBorder)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                    TextField("", text: Binding(get: { pair.right }, set: { updateCorrection(index, wrong: pair.wrong, right: $0) }))
                        .textFieldStyle(.roundedBorder)
                    Button {
                        removeCorrection(index)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(t("删除这条纠错", "Remove"))
                }
                .font(.caption)
            }
            HStack(spacing: 6) {
                TextField(t("听错成 / 识别成（如 温凯街）", "Comes out as (e.g. Jon Do)"), text: Binding(get: { state.wrongDraft }, set: { state.wrongDraft = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addCorrection() }
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                TextField(t("改成（如 温开杰）", "Should be (e.g. John Doe)"), text: Binding(get: { state.rightDraft }, set: { state.rightDraft = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addCorrection() }
                Button(t("添加", "Add")) { addCorrection() }
                    .controlSize(.small)
                    .disabled(state.wrongDraft.trimmingCharacters(in: .whitespaces).isEmpty || state.rightDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .font(.caption)
            Text(t("左边可以写几种错法，用顿号或斜杠隔开。正确写法也会当作这次用的词放进提示。", "List several wrong spellings with a slash. The right spelling also counts as a term for this job."))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Budget

    private func budgetBlock(_ lines: [SessionBudgetLine]) -> some View {
        let promptLines = lines.filter(\.takesPrompt)
        let shown = state.showAllBudgets ? lines : Array(promptLines.prefix(1))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("提示名额", "Prompt room"))
                    .font(.caption.weight(.semibold))
                Spacer()
                Button(state.showAllBudgets ? t("只看字幕转写", "Transcription only") : t("看全部模型", "All models")) {
                    state.showAllBudgets.toggle()
                }
                .buttonStyle(.link)
                .font(.caption2)
            }
            ForEach(shown) { line in
                budgetRow(line)
            }
        }
    }

    private func budgetRow(_ line: SessionBudgetLine) -> some View {
        let unit = SessionBudget.unitLabel(line.spec.unit, lang)
        let capacity = max(1, line.spec.capacity)
        let overShare = line.sessionUsed > line.shareLimit
        let hasDropped = !line.dropped.isEmpty
        let color: Color = hasDropped ? LexiconPalette.terracotta : (overShare ? LexiconPalette.ochre : LexiconPalette.slate)

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(line.label).font(.caption)
                Spacer()
                if line.takesPrompt {
                    let approx = line.spec.unit == .tokens ? t("约 ", "≈ ") : ""
                    Text("\(approx)\(line.sessionUsed) / \(line.spec.capacity) \(unit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(color)
                }
            }
            if line.takesPrompt {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(LexiconPalette.track)
                        Capsule().fill(color)
                            .frame(width: max(2, geo.size.width * CGFloat(min(1, Double(line.sessionUsed) / Double(capacity)))))
                        Rectangle()
                            .fill(Color.primary.opacity(0.45))
                            .frame(width: 1.5, height: 10)
                            .offset(x: geo.size.width * CGFloat(Double(line.shareLimit) / Double(capacity)) - 0.75)
                    }
                }
                .frame(height: 6)
                Text(budgetNote(line, unit: unit))
                    .font(.caption2)
                    .foregroundStyle(hasDropped ? LexiconPalette.terracotta : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(line.spec.isPerSegment
                    ? t("按段落带入：每段只带这一段里出现的词，不占固定名额。", "Per segment: each segment carries only the terms it mentions.")
                    : t("这个模型不用提示词，这些词只用于识别后的自动纠错。", "This model takes no prompt; terms are used for correction only."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func budgetNote(_ line: SessionBudgetLine, unit: String) -> String {
        let pct = Int(((lexiconStore?.sessionShare ?? 0.4) * 100).rounded())
        if !line.dropped.isEmpty {
            let names = line.dropped.prefix(6).joined(separator: "、")
            let more = line.dropped.count > 6 ? t(" 等", " …") : ""
            return t(
                "有 \(line.dropped.count) 个词放不下：\(names)\(more)。它们不会放进提示，只用于识别后的自动纠错；把重要的词拖到前面，或删掉不常出现的词。",
                "\(line.dropped.count) terms do not fit: \(names)\(more). They are used for correction only; drag important ones forward."
            )
        }
        if line.sessionUsed > line.shareLimit {
            return t(
                "已超过这次用的词的份额（\(pct)%，约 \(line.shareLimit) \(unit)），多出的部分借用了其他词没用完的名额，暂时都放得下。",
                "Over this layer's \(pct)% share (\(line.shareLimit)); the extra borrows room other layers left free."
            )
        }
        return t(
            "竖线是这次用的词的份额（\(pct)%，约 \(line.shareLimit) \(unit)），剩下的名额留给常用领域词。",
            "The tick marks this layer's \(pct)% share (\(line.shareLimit)); the rest is left for domain terms."
        )
    }

    // MARK: Mutations

    private func write(terms: [String], corrections: [(wrong: String, right: String)]) {
        let items = terms.map { SessionTermItem.term($0) } + corrections.map { SessionTermItem.correction(wrong: $0.wrong, right: $0.right) }
        text = SessionTermsCodec.serialize(items)
    }

    private func draftChanged(_ newValue: String) {
        let pasted = newValue.count - state.draft.count > 1
        let endsWithCJKSpace: Bool = {
            guard let last = newValue.last, last.isWhitespace else { return false }
            let before = newValue.dropLast().last { !$0.isWhitespace }
            return SessionTermsCodec.isCJK(before)
        }()
        let hasSeparator = newValue.contains { SessionTermsCodec.hardSeparators.contains($0) }
            || (SessionTermsCodec.firstArrow(in: newValue) == nil && newValue.contains { SessionTermsCodec.slashes.contains($0) })
        if pasted || endsWithCJKSpace || hasSeparator {
            commit(newValue, keepTail: !pasted && !endsWithCJKSpace)
        } else {
            state.draft = newValue
        }
    }

    private func commitDraft() {
        commit(state.draft, keepTail: false)
    }

    /// Adds what was typed; with `keepTail`, an unfinished piece after the last separator stays in the field.
    private func commit(_ raw: String, keepTail: Bool) {
        var body = raw
        var tail = ""
        if keepTail, let lastSep = raw.lastIndex(where: { SessionTermsCodec.hardSeparators.contains($0) || SessionTermsCodec.slashes.contains($0) }) {
            body = String(raw[..<lastSep])
            tail = String(raw[raw.index(after: lastSep)...])
        }
        let added = SessionTermsCodec.parse(body)
        // The field only refreshes when the bound value changes: if `draft` was already equal to
        // `tail` (usually ""), a paste would stay visible. Set the raw text first, then the tail.
        state.draft = raw
        let editorState = state
        DispatchQueue.main.async { editorState.draft = tail }
        guard !added.isEmpty else { return }
        var terms = plainTerms
        var pairs = corrections
        for item in added {
            switch item {
            case .term(let t):
                if !terms.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { terms.append(t) }
            case .correction(let w, let r):
                if !pairs.contains(where: { $0.wrong == w && $0.right == r }) { pairs.append((w, r)) }
            }
        }
        write(terms: terms, corrections: pairs)
    }

    private func finishEditing(_ index: Int) {
        var terms = plainTerms
        guard terms.indices.contains(index) else { state.editingIndex = nil; return }
        let replacement = SessionTermsCodec.parse(state.editingText).map(\.canonical)
        terms.remove(at: index)
        terms.insert(contentsOf: replacement, at: index)
        state.editingIndex = nil
        write(terms: terms, corrections: corrections)
    }

    private func removeTerm(at index: Int) {
        var terms = plainTerms
        guard terms.indices.contains(index) else { return }
        terms.remove(at: index)
        write(terms: terms, corrections: corrections)
    }

    private func moveTerm(from: Int, to: Int) {
        var terms = plainTerms
        guard terms.indices.contains(from), terms.indices.contains(to), from != to else { return }
        let term = terms.remove(at: from)
        terms.insert(term, at: to)
        write(terms: terms, corrections: corrections)
    }

    private func addCorrection() {
        let right = SessionTermsCodec.clean(state.rightDraft)
        let wrongs = state.wrongDraft
            .split(whereSeparator: { SessionTermsCodec.slashes.contains($0) || $0 == "、" || $0 == "," || $0 == "，" })
            .map { SessionTermsCodec.clean(String($0)) }
            .filter { !$0.isEmpty && $0 != right }
        guard !right.isEmpty, !wrongs.isEmpty else { return }
        var pairs = corrections
        for w in wrongs where !pairs.contains(where: { $0.wrong == w && $0.right == right }) {
            pairs.append((w, right))
        }
        state.wrongDraft = ""
        state.rightDraft = ""
        write(terms: plainTerms, corrections: pairs)
    }

    private func updateCorrection(_ index: Int, wrong: String, right: String) {
        var pairs = corrections
        guard pairs.indices.contains(index) else { return }
        pairs[index] = (wrong, right)
        // Keep a half-typed row instead of dropping it: an empty side is stored as-is until removed.
        let items = plainTerms.map { SessionTermItem.term($0) } + pairs.map { pair -> SessionTermItem in
            pair.wrong.isEmpty || pair.right.isEmpty ? .term(pair.right.isEmpty ? pair.wrong : pair.right) : .correction(wrong: pair.wrong, right: pair.right)
        }
        text = SessionTermsCodec.serialize(items)
    }

    private func removeCorrection(_ index: Int) {
        var pairs = corrections
        guard pairs.indices.contains(index) else { return }
        pairs.remove(at: index)
        write(terms: plainTerms, corrections: pairs)
    }
}
