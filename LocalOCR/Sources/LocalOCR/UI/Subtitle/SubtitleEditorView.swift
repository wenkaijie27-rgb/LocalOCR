import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

/// Proofreading window for a finished transcript: edit any line, and the same mistake is found
/// across the whole file, replaced in one click, and remembered in the domain lexicon.
struct SubtitleEditorView: View {
    @Bindable var settings: AppSettings
    @Bindable var session: SubtitleProofreadSession
    let subtitleManager: SubtitleManager
    let lexiconStore: LexiconStore?
    let uiState: UIInteractionState

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 12)

            if session.pendingPair != nil {
                correctionPanel
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }

            if !session.suggestions.isEmpty {
                suggestionsPanel
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }

            if session.hasDocument && session.hasSpeakers {
                speakersBar
                    .padding(.horizontal, 24)
                    .padding(.bottom, DS.Space.s)
            }

            if session.hasDocument && session.pendingPair == nil && session.suggestions.isEmpty {
                Text(t("直接在下面改字：改完按回车或停顿 1 秒，会自动在全片查找相同或读音相近的错写。", "Edit a line below; press Return or pause for a second and the same mistake is searched across the file."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }

            Divider().opacity(0.28)

            if session.hasDocument {
                cueList
            } else {
                emptyState
            }

            if let msg = session.statusMessage {
                Divider().opacity(0.28)
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        .background(UnsavedChangesGuard(session: session, lang: lang))
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(t("字幕校对", "Subtitle Proofreading"))
                    .font(.title3.weight(.semibold))
                Text(session.document?.fileURL.lastPathComponent ?? t("改一个词，全片相同的错一起改，并记进领域词库", "Fix one word, fix it everywhere, and remember it"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if session.hasDocument {
                TextField(t("搜索字幕", "Search"), text: $session.searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 160)
            }
            Button(t("打开字幕文件…", "Open Subtitle…")) { openFile() }
            if session.hasDocument {
                Menu {
                    Button(t("重译为双语字幕", "Re-translate (Bilingual)")) {
                        retranslate(mode: .bilingual)
                    }
                    Button(t("重译为仅译文字幕", "Re-translate (Translation Only)")) {
                        retranslate(mode: .translatedOnly)
                    }
                } label: {
                    if session.isRetranslating {
                        HStack(spacing: DS.Space.xs) {
                            ProgressView().controlSize(.mini)
                            Text(t("重译中…", "Translating…"))
                        }
                    } else {
                        Label(t("重译", "Re-translate"), systemImage: "character.bubble")
                    }
                }
                .disabled(session.isRetranslating)

                Menu {
                    Button(t("导出会议纪要 (.md)…", "Export Minutes (.md)…")) {
                        exportMinutes(includeAISummary: false)
                    }
                    Button(t("导出会议纪要（附带 AI 摘要）…", "Export Minutes (with AI Summary)…")) {
                        exportMinutes(includeAISummary: true)
                    }
                } label: {
                    if session.isExportingMinutes {
                        HStack(spacing: DS.Space.xs) {
                            ProgressView().controlSize(.mini)
                            Text(t("导出中…", "Exporting…"))
                        }
                    } else {
                        Label(t("导出纪要", "Minutes"), systemImage: "doc.text")
                    }
                }
                .disabled(session.isExportingMinutes)
            }
            Button(t("撤销", "Undo")) { session.undo() }
                .disabled(!session.canUndo)
                .keyboardShortcut("z", modifiers: .command)
            Button(session.isDirty ? t("保存", "Save") : t("已保存", "Saved")) { save() }
                .disabled(!session.hasDocument || !session.isDirty)
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "text.badge.checkmark")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text(t("在任务列表里点「校对」，或打开 .srt / .vtt 文件", "Click Proofread in the task list, or open an .srt / .vtt file"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: Speakers

    private var speakersBar: some View {
        let speakers = session.speakerSummary
        return HStack(spacing: DS.Space.s) {
            Image(systemName: "person.2")
                .foregroundStyle(.secondary)
            Text(t("说话人", "Speakers"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: DS.Space.xs) {
                    ForEach(speakers) { speaker in
                        Menu {
                            Button(t("改名…", "Rename…")) {
                                session.renameDraft = speaker.name
                                session.renamingSpeaker = speaker.name
                            }
                            let others = speakers.filter { $0.name != speaker.name }
                            if !others.isEmpty {
                                Menu(t("合并到", "Merge into")) {
                                    ForEach(others) { other in
                                        Button(other.name) { session.renameSpeaker(speaker.name, to: other.name) }
                                    }
                                }
                            }
                        } label: {
                            Text("\(speaker.name) · \(speaker.lines)")
                                .font(.caption)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .padding(.horizontal, DS.Space.s)
                        .padding(.vertical, DS.Space.xs)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .help(t("改名或合并这个说话人", "Rename or merge this speaker"))
                    }
            }
            InfoButton(t("改名会改掉全文件里这个说话人的每一行；把两个说话人合并成一个，选「合并到」。标着「说话人 ?」的行是没把握的短句，可以在那一行右边选是谁。都能撤销。", "Renaming changes every line of that speaker. To make two speakers one, use Merge into. Lines marked \"Speaker ?\" were unclear; pick who it was at the right of the line. All can be undone."))
        }
        .alert(t("给说话人改名", "Rename Speaker"), isPresented: Binding(get: { session.renamingSpeaker != nil }, set: { if !$0 { session.renamingSpeaker = nil } })) {
            TextField(t("名字", "Name"), text: $session.renameDraft)
            Button(t("改名", "Rename")) {
                if let old = session.renamingSpeaker { session.renameSpeaker(old, to: session.renameDraft) }
                session.renamingSpeaker = nil
            }
            Button(t("取消", "Cancel"), role: .cancel) { session.renamingSpeaker = nil }
        } message: {
            Text(t("全文件里「\(session.renamingSpeaker ?? "")」的每一行都会改；用已有的名字就是合并。", "Every line of \"\(session.renamingSpeaker ?? "")\" changes; an existing name merges the two."))
        }
    }

    @ViewBuilder
    private func unsureSpeakerMenu(_ i: Int) -> some View {
        if let doc = session.document, doc.cues.indices.contains(i),
           let split = SubtitleProofreadSession.splitSpeaker(doc.cues[i].text, known: session.knownSpeakers),
           split.name.hasSuffix("?") {
            Menu {
                ForEach(session.speakerSummary.filter { !$0.name.hasSuffix("?") }) { speaker in
                    Button(speaker.name) { session.setSpeaker(at: i, to: speaker.name) }
                }
            } label: {
                Text(t("是谁？", "Who?"))
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(t("这句没把握是谁说的，选一个说话人", "Unclear who said this; pick a speaker"))
        }
    }

    // MARK: Correction panel

    private var correctionPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "wand.and.stars")
                    .foregroundStyle(.tint)
                Text(t("把", "Change"))
                TextField("", text: $session.pairWrongDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                    .onSubmit { session.rescan() }
                Text(t("统一改成", "to"))
                TextField("", text: $session.pairRightDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                    .onSubmit { session.rescan() }
                Button(t("重新查找", "Search Again")) { session.rescan() }
                Spacer()
                Button(t("忽略", "Dismiss")) { session.dismissPair() }
            }
            .font(.callout)

            Text(session.candidates.isEmpty
                ? t("全片没有找到其他相似写法。", "No other similar spellings found.")
                : t("全片找到 \(session.candidates.count) 处读音或字形相近的写法，勾选要替换的：", "Found \(session.candidates.count) similar spellings — tick the ones to replace:"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !session.candidates.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(session.candidates) { candidate in
                            candidateRow(candidate)
                        }
                    }
                }
                .macOSInnerTextScrollGutter()
                .frame(height: min(180, CGFloat(session.candidates.count) * 26 + 4))
            }

            HStack(spacing: 12) {
                Toggle(t("同时记进领域词库（下次自动改对）", "Also remember in the domain lexicon"), isOn: $session.learnToLexicon)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                if session.isRetranscribing {
                    ProgressView(value: retranscribeFraction)
                        .frame(width: 80)
                    Text("\(session.retranscribeDone)/\(session.retranscribeTotal)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if session.document?.mediaURL != nil {
                    Button(t("用新词重新识别选中的 \(checkedCueCount) 段", "Re-recognise \(checkedCueCount) cues")) {
                        retranscribe()
                    }
                    .disabled(checkedCueCount == 0 || session.isRetranscribing)
                    .help(t("把这几句的音频合在一起再跑一次 Whisper，提示里只放新词、本次专属词和钉住的词。结果会列出来让你对比后再采用，不会直接覆盖。", "Runs Whisper once more on just these cues (prompt: the new word, session terms, pinned). Results are shown for review, never applied automatically."))
                }
                Button(t("替换选中的 \(session.checkedCount) 处", "Replace \(session.checkedCount)")) {
                    session.applyChecked(learn: learnClosure)
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.isRetranscribing || (session.checkedCount == 0 && !session.learnToLexicon))
            }
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
        }
    }

    // MARK: Re-recognition suggestions

    private var suggestionsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.badge.magnifyingglass").foregroundStyle(.tint)
                Text(t("重新识别的结果（\(session.suggestions.count) 段）：对比后再决定用不用", "Re-recognised (\(session.suggestions.count)): compare before using"))
                    .font(.callout.weight(.medium))
                Spacer()
                let withTerm = session.suggestions.filter(\.containsTerm).count
                if withTerm > 0 && withTerm < session.suggestions.count {
                    Button(t("只采用含新词的 \(withTerm) 段", "Use \(withTerm) with the word")) { session.acceptAllSuggestions(onlyWithTerm: true) }
                        .controlSize(.small)
                }
                Button(t("全部采用", "Use all")) { session.acceptAllSuggestions() }
                    .controlSize(.small)
                Button(t("全部放弃", "Discard all")) { session.discardAllSuggestions() }
                    .controlSize(.small)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(session.suggestions) { suggestion in
                        suggestionRow(suggestion)
                    }
                }
            }
            .macOSInnerTextScrollGutter()
            .frame(height: min(240, CGFloat(session.suggestions.count) * 58 + 4))
        }
        .padding(12)
        .background(Color.green.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.green.opacity(0.25), lineWidth: 1)
        }
    }

    private func suggestionRow(_ suggestion: SubtitleRetranscribeSuggestion) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(timeLabel(suggestion.cueIndex))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(t("现在", "Now")).font(.caption2).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
                    Text(suggestion.original).font(.callout).foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(t("新的", "New")).font(.caption2).foregroundStyle(.green).frame(width: 30, alignment: .leading)
                    Text(suggestion.proposed).font(.callout)
                    if !suggestion.containsTerm {
                        Text(t("没识别出新词", "word not heard"))
                            .font(.caption2)
                            .padding(.horizontal, 4)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
            }
            Spacer(minLength: 6)
            Button(t("采用", "Use")) { session.acceptSuggestion(suggestion.id) }
                .controlSize(.small)
            Button(t("放弃", "Discard")) { session.discardSuggestion(suggestion.id) }
                .controlSize(.small)
        }
    }

    private var retranscribeFraction: Double {
        guard session.retranscribeTotal > 0 else { return 0 }
        return min(1, max(0, Double(session.retranscribeDone) / Double(session.retranscribeTotal)))
    }

    private var checkedCueCount: Int {
        Set(session.candidates.filter { session.checked.contains($0.id) }.map(\.cueIndex)).count
    }

    private func candidateRow(_ c: SubtitleFixCandidate) -> some View {
        Button {
            session.toggle(c)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: session.checked.contains(c.id) ? "checkmark.square.fill" : "square")
                    .foregroundStyle(session.checked.contains(c.id) ? Color.accentColor : .secondary)
                Text(timeLabel(c.cueIndex))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .leading)
                highlighted(c)
                    .font(.callout)
                    .lineLimit(2)
                Spacer(minLength: 6)
                Text(matchLabel(c.match))
                    .font(.caption2)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 0)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func highlighted(_ c: SubtitleFixCandidate) -> Text {
        guard let doc = session.document, doc.cues.indices.contains(c.cueIndex) else { return Text(c.original) }
        let chars = Array(doc.cues[c.cueIndex].text)
        guard c.offset + c.length <= chars.count else { return Text(c.original) }
        let before = String(chars[..<c.offset])
        let after = String(chars[(c.offset + c.length)...])
        return Text(before)
            + Text(c.original).foregroundColor(.red).strikethrough()
            + Text(c.replacement).foregroundColor(.green).bold()
            + Text(after)
    }

    private func matchLabel(_ m: SubtitleFixCandidate.Match) -> String {
        switch m {
        case .exact: t("同一错法", "Same typo")
        case .phonetic: t("读音相同", "Sounds same")
        case .similar: t("读音相近", "Sounds close")
        }
    }

    // MARK: Cue list

    private var cueList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(session.visibleIndices, id: \.self) { i in
                    cueRow(i)
                }
            }
        }
        .macOSScrollGutter(leading: 20, trailing: 22, top: 8, bottom: 12, indicatorTrailing: 4, indicatorVertical: 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cueRow(_ i: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(timeLabel(i))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            TextField("", text: Binding(
                get: { session.drafts.indices.contains(i) ? session.drafts[i] : "" },
                set: { newValue in
                    guard session.drafts.indices.contains(i) else { return }
                    session.drafts[i] = newValue
                    session.draftChanged(i)
                }
            ), axis: .vertical)
            .textFieldStyle(.plain)
            .font(.body)
            .onSubmit { session.commit(i) }
            unsureSpeakerMenu(i)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(rowBackground(i), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func rowBackground(_ i: Int) -> Color {
        if session.candidates.contains(where: { $0.cueIndex == i }) { return Color.orange.opacity(0.10) }
        return Color.primary.opacity(i.isMultiple(of: 2) ? 0.025 : 0)
    }

    private func timeLabel(_ i: Int) -> String {
        guard let doc = session.document, doc.cues.indices.contains(i),
              let r = SubtitleTiming.parse(doc.cues[i].timing) else { return "#\(i + 1)" }
        return SubtitleTiming.label(r.start)
    }

    // MARK: Actions

    private var learnClosure: ((String, String) -> Void)? {
        guard let lexiconStore else { return nil }
        return { wrong, right in _ = lexiconStore.learnCorrection(wrong: wrong, right: right) }
    }

    private func retranscribe() {
        let manager = subtitleManager
        let session = session
        Task {
            await session.retranscribeChecked { media, ranges, terms in
                try await manager.retranscribe(mediaURL: media, ranges: ranges, extraTerms: terms) { done, total in
                    session.setRetranscribeProgress(done: done, total: total)
                }
            }
        }
    }

    private func save() {
        do {
            try session.save()
        } catch {
            session.statusMessage = t("保存失败：", "Save failed: ") + error.localizedDescription
        }
    }

    private func retranslate(mode: SubtitleTranslateMode) {
        guard let doc = session.document, !session.isRetranslating else { return }
        if session.isDirty {
            do {
                try session.save()
            } catch {
                session.statusMessage = t("保存失败，未开始重译：", "Save failed before re-translating: ") + error.localizedDescription
                return
            }
        }
        session.setRetranslating(true)
        session.statusMessage = t("正在按校对后的原文重译…", "Re-translating from the edited transcript…")
        let manager = subtitleManager
        let session = session
        Task { @MainActor in
            defer { session.setRetranslating(false) }
            do {
                let outs = try await manager.retranslateSubtitle(fileURL: doc.fileURL, mode: mode)
                let names = outs.map(\.lastPathComponent).joined(separator: "、")
                session.statusMessage = L10n.t("已完成重译并保存：\(names)", "Re-translated and saved: \(names)", settings.appLanguage)
            } catch {
                session.statusMessage = L10n.t("重译失败：\(error.localizedDescription)", "Re-translation failed: \(error.localizedDescription)", settings.appLanguage)
            }
        }
    }

    private func exportMinutes(includeAISummary: Bool) {
        guard let doc = session.document, !session.isExportingMinutes else { return }
        if session.isDirty {
            try? session.save()
        }
        let stem = doc.fileURL.deletingPathExtension().lastPathComponent
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(stem)_minutes.md"
        guard panel.runModal() == .OK, let destURL = panel.url else { return }

        let cues = doc.cues
        let speakers = session.knownSpeakers
        let lang = settings.appLanguage
        let settingsRef = settings
        let mlxRef = subtitleManager.mlxManager
        session.setExportingMinutes(true)
        Task { @MainActor in
            defer { session.setExportingMinutes(false) }
            var aiSummary: String?
            var summaryNote = ""
            if includeAISummary {
                do {
                    aiSummary = try await MeetingMinutesExporter.generateAISummary(
                        cues: cues,
                        knownSpeakers: speakers,
                        settings: settingsRef,
                        mlxManager: mlxRef
                    )
                } catch {
                    summaryNote = L10n.t("（AI 摘要未生成：\(error.localizedDescription)，已保留模板）", " (AI summary skipped: \(error.localizedDescription); template kept)", lang)
                }
            }
            let md = MeetingMinutesExporter.renderMarkdown(
                cues: cues,
                knownSpeakers: speakers,
                options: MeetingMinutesOptions(
                    title: stem,
                    recordedAt: Date(),
                    language: lang,
                    includeTimestamps: true,
                    mergeConsecutiveSpeakerTurns: true,
                    aiSummaryMarkdown: aiSummary
                )
            )
            do {
                try Data(md.utf8).write(to: destURL, options: .atomic)
                session.statusMessage = L10n.t("会议纪要已导出：\(destURL.lastPathComponent)\(summaryNote)", "Exported meeting minutes: \(destURL.lastPathComponent)\(summaryNote)", lang)
            } catch {
                session.statusMessage = L10n.t("导出纪要失败：\(error.localizedDescription)", "Failed to export minutes: \(error.localizedDescription)", lang)
            }
        }
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Self.open(url: url, outputs: [], mediaURL: Self.guessMedia(for: url), session: session)
    }

    static func open(url: URL, outputs: [URL], mediaURL: URL?, session: SubtitleProofreadSession) {
        do {
            session.open(try SubtitleEditDocument.load(fileURL: url, outputs: outputs, mediaURL: mediaURL))
        } catch {
            session.statusMessage = L10n.now("打开失败：\(error.localizedDescription)", "Could not open: \(error.localizedDescription)")
        }
    }

    /// A video or audio file next to the subtitle with the same name, so single cues can be re-recognised.
    static func guessMedia(for subtitle: URL) -> URL? {
        let stem = subtitle.deletingPathExtension()
        for ext in SubtitleManager.supportedMediaExtensions.sorted() {
            let candidate = stem.appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }
}

/// Asks before closing the proofreading window with unsaved edits. Installs itself as the window's
/// delegate and forwards everything else to SwiftUI's own delegate.
private struct UnsavedChangesGuard: NSViewRepresentable {
    let session: SubtitleProofreadSession
    let lang: AppLanguage

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { context.coordinator.attach(to: view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.session = session
        context.coordinator.lang = lang
        DispatchQueue.main.async { context.coordinator.attach(to: nsView.window) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(session: session, lang: lang) }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        var session: SubtitleProofreadSession
        var lang: AppLanguage
        private weak var window: NSWindow?
        nonisolated(unsafe) private weak var original: NSWindowDelegate?

        init(session: SubtitleProofreadSession, lang: AppLanguage) {
            self.session = session
            self.lang = lang
        }

        func attach(to window: NSWindow?) {
            guard let window, window !== self.window || window.delegate !== self else { return }
            if window.delegate !== self { original = window.delegate }
            self.window = window
            window.delegate = self
        }

        override func responds(to aSelector: Selector!) -> Bool {
            super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
        }

        override func forwardingTarget(for aSelector: Selector!) -> Any? {
            if let original, original.responds(to: aSelector) { return original }
            return super.forwardingTarget(for: aSelector)
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard session.isDirty else { return original?.windowShouldClose?(sender) ?? true }
            let alert = NSAlert()
            alert.messageText = L10n.t("字幕还有没保存的修改", "The subtitles have unsaved changes", lang)
            alert.informativeText = L10n.t("关闭前要保存吗？不保存的话，这次的修改会丢失。", "Save before closing? Unsaved edits will be lost.", lang)
            alert.addButton(withTitle: L10n.t("保存", "Save", lang))
            alert.addButton(withTitle: L10n.t("取消", "Cancel", lang))
            alert.addButton(withTitle: L10n.t("不保存", "Don't Save", lang))
            alert.buttons[2].hasDestructiveAction = true
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                do {
                    try session.save()
                    return true
                } catch {
                    session.statusMessage = L10n.t("保存失败：", "Save failed: ", lang) + error.localizedDescription
                    return false
                }
            case .alertThirdButtonReturn:
                session.revertToSaved()
                return true
            default:
                return false
            }
        }
    }
}
