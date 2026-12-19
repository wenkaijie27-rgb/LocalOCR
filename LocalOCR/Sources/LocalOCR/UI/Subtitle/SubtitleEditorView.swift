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
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 10)

            if session.pendingPair != nil {
                correctionPanel
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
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
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(settings.appAppearanceMode.colorScheme)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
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
            Text(t("在「视频生成字幕」的任务列表里点「校对」，或打开一个 .srt / .vtt 文件", "Click Proofread on a finished subtitle job, or open an .srt / .vtt file"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    // MARK: Correction panel

    private var correctionPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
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
                .frame(maxHeight: 180)
            }

            HStack(spacing: 10) {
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
                    .help(t("只重新跑这几句对应的音频，把正确的词放进 Whisper 提示里", "Runs Whisper again only on these cues, with the corrected term in the prompt"))
                }
                Button(t("替换选中的 \(session.checkedCount) 处", "Replace \(session.checkedCount)")) {
                    session.applyChecked(learn: learnClosure)
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.isRetranscribing || (session.checkedCount == 0 && !session.learnToLexicon))
            }
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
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
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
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
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(session.visibleIndices, id: \.self) { i in
                    cueRow(i)
                }
            }
        }
        .macOSScrollGutter(leading: 20, trailing: 22, top: 8, bottom: 12, indicatorTrailing: 4, indicatorVertical: 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cueRow(_ i: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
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
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(rowBackground(i), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
            session.statusMessage = "打开失败：\(error.localizedDescription)"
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
