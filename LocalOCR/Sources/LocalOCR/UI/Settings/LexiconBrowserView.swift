import AppKit
import LocalOCRCore
import Observation
import SwiftUI

/// View state for the lexicon browser (no `@State` in views — project rule).
@MainActor
@Observable
final class LexiconBrowserState {
    /// Node keys selected in each column, left to right.
    var columnPath: [String] = []
    var searchText: String = ""
    var onlySelected: Bool = false
    var sortByFrequency: Bool = true
    /// Which model's front budget the bar shows: "whisper" | "vision" | "vlm" | "translation".
    var budgetTarget: String = "whisper"
    var newPresetName: String = ""
    var learnWrong: String = ""
    var learnRight: String = ""
    var statusMessage: String?
}

/// Finder-column lexicon tree (design §2): domain › sub-domain › topic › terms, tri-state checkboxes,
/// pinning, a live per-model front-budget bar, scene presets and the correction-learning box.
struct LexiconBrowserView: View {
    @Bindable var settings: AppSettings
    let lexiconStore: LexiconStore
    let termPackManager: TermPackManager
    let state: LexiconBrowserState
    let onLexiconChanged: () -> Void

    private static let entryDisplayLimit = 600
    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        let _ = termPackManager.revision
        VStack(alignment: .leading, spacing: 12) {
            budgetCard
            columnsCard
            presetsAndLearningCard
        }
        .onAppear { lexiconStore.ensureFresh() }
        .onChange(of: termPackManager.revision) { _, _ in lexiconStore.ensureFresh() }
    }

    // MARK: - Budget bar

    private var budgetSpecs: [(id: String, label: String, spec: TermInjectionSpec)] {
        [
            ("whisper", t("Whisper 字幕", "Whisper"), .whisper(modelID: settings.subtitleModel)),
            ("vision", "Apple Vision", .appleVision),
            ("vlm", t("MLX 精识别", "MLX VLM"), .vlm(modelID: settings.selectedVLMModel)),
            ("translation", t("翻译", "Translation"), .translation(engineKey: settings.translationEngine.backendKey, modelID: settings.selectedTranslationModel)),
        ]
    }

    private var budgetCard: some View {
        let current = budgetSpecs.first { $0.id == state.budgetTarget } ?? budgetSpecs[0]
        let scope = LexiconStore.scope(for: current.spec)
        let alloc = lexiconStore.previewAllocation(for: current.spec, scope: scope)

        return card(title: t("当前模型的前置预算", "Front-injection budget of the current model")) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: Binding(get: { state.budgetTarget }, set: { state.budgetTarget = $0 })) {
                    ForEach(budgetSpecs, id: \.id) { item in
                        Text(item.label).tag(item.id)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if current.spec.capacity > 0 && !current.spec.isPerSegment {
                    ProgressView(value: min(1, max(0, Double(alloc.used) / Double(max(1, alloc.capacity)))))
                        .tint(alloc.used >= alloc.capacity ? .orange : .accentColor)
                }

                Text(budgetSummary(current.spec, alloc))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !alloc.frontTerms.isEmpty && !current.spec.isPerSegment {
                    Text(t("前置：", "Front: ") + alloc.frontTerms.prefix(24).joined(separator: "、") + (alloc.frontTerms.count > 24 ? "…" : ""))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }
        }
    }

    private func budgetSummary(_ spec: TermInjectionSpec, _ alloc: LexiconAllocation) -> String {
        let name = spec.displayName
        switch spec.channel {
        case .none:
            return t(
                "\(name)：不注入提示词（固定任务提示 / 无提示引擎）。已选 \(alloc.selectedCount) 词全部进入后置纠错\(spec.modelID == "google" || spec.modelID == "microsoft" ? "，翻译时以原文预替换保证译法" : "")。",
                "\(name): no prompt injection. All \(alloc.selectedCount) selected terms go to post-correction."
            )
        case .mtTermTemplate:
            return t(
                "\(name)：按段检索，每段只用官方术语模板注入本段命中的词（≤\(spec.capacity) 条）；译文缺词会自动预替换重译。可用词 \(alloc.selectedCount) 条。",
                "\(name): per-segment retrieval, official terminology template with ≤\(spec.capacity) hits per segment; missing terms trigger a pre-substituted retry. \(alloc.selectedCount) usable terms."
            )
        case .llmGlossary:
            return t(
                "\(name)：按段检索，每段只注入命中词（≤\(spec.capacity) token）；译文缺词会自动重译。可用词 \(alloc.selectedCount) 条。",
                "\(name): per-segment hits only (≤\(spec.capacity) tokens); missing terms trigger a retry. \(alloc.selectedCount) usable terms."
            )
        case .whisperPrompt, .vlmPromptHint:
            return t(
                "\(name)：已选 \(alloc.selectedCount) 词 → 前置 \(alloc.frontTerms.count) 词（≈\(alloc.used)/\(alloc.capacity) token）· 其余 \(alloc.rearEntries.count) 词进入后置纠错",
                "\(name): \(alloc.selectedCount) selected → \(alloc.frontTerms.count) in front (≈\(alloc.used)/\(alloc.capacity) tokens) · \(alloc.rearEntries.count) to post-correction"
            )
        case .visionCustomWords:
            return t(
                "\(name)：已选 \(alloc.selectedCount) 词 → customWords \(alloc.frontTerms.count)/\(alloc.capacity) 条（截图时先快扫判断领域再挑词）· 其余 \(alloc.rearEntries.count) 词进入字形纠错",
                "\(name): \(alloc.selectedCount) selected → \(alloc.frontTerms.count)/\(alloc.capacity) customWords (domain picked by a fast pass) · \(alloc.rearEntries.count) to glyph correction"
            )
        }
    }

    // MARK: - Columns

    private var columnsCard: some View {
        let tree = lexiconStore.tree
        var columns: [(parent: String?, nodes: [LexiconTreeNode])] = [(nil, tree.children(of: nil))]
        for key in state.columnPath {
            let kids = tree.children(of: key)
            if kids.isEmpty { break }
            columns.append((key, kids))
        }
        let leafKey = state.columnPath.last

        return card(title: t("领域词库树（勾选决定哪些词参与，预算决定哪些放前面）", "Lexicon tree (checks choose terms; budgets choose what goes first)")) {
            VStack(alignment: .leading, spacing: 8) {
                if tree.entries.isEmpty {
                    Text(t("还没有词：先在「视频字幕」页安装开源术语包，或在「翻译与漫画」页新建自己的词库。", "No terms yet: install term packs (Subtitles tab) or create your own lexicon (Translation tab)."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { depth, column in
                            nodeColumn(column.nodes, depth: depth)
                            Divider()
                        }
                        entryColumn(nodeKey: leafKey)
                    }
                    .frame(height: 340)
                }
                .macOSInnerTextScrollGutter(trailing: 0)

                HStack(spacing: 10) {
                    Text(t("已选 \(lexiconStore.selectedCount()) / \(tree.entries.count) 词 · 钉住 \(lexiconStore.selection.pinned.count)", "Selected \(lexiconStore.selectedCount()) / \(tree.entries.count) · Pinned \(lexiconStore.selection.pinned.count)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(t("在 Finder 中显示词包", "Reveal Packs in Finder")) {
                        termPackManager.openTermPacksDirectory()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func nodeColumn(_ nodes: [LexiconTreeNode], depth: Int) -> some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(nodes) { node in
                    nodeRow(node, depth: depth)
                }
            }
            .padding(.vertical, 4)
        }
        .macOSInnerTextScrollGutter(leading: 4, trailing: 10)
        .frame(width: 190)
    }

    private func nodeRow(_ node: LexiconTreeNode, depth: Int) -> some View {
        let nodeState = lexiconStore.state(ofNode: node.id)
        let counts = lexiconStore.nodeCounts(node.id)
        let isOpen = state.columnPath.count > depth && state.columnPath[depth] == node.id
        let hasChildren = !node.childKeys.isEmpty

        return HStack(spacing: 6) {
            Button {
                lexiconStore.setNode(node.path, selected: nodeState != .all)
                onLexiconChanged()
            } label: {
                Image(systemName: Self.checkboxSymbol(nodeState))
                    .foregroundStyle(nodeState == .none ? Color.secondary : Color.accentColor)
            }
            .buttonStyle(.plain)
            .help(t("全选 / 取消此分支", "Select / clear this branch"))

            Text(node.name)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Text("\(counts.selected)/\(counts.total)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            if hasChildren {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(isOpen ? Color.accentColor.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture {
            var next = Array(state.columnPath.prefix(depth))
            next.append(node.id)
            state.columnPath = next
        }
    }

    private func entryColumn(nodeKey: String?) -> some View {
        let tree = lexiconStore.tree
        let base: [LexiconEntry] = nodeKey.map { tree.entries(in: $0, recursive: true) } ?? []
        let query = state.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var filtered = base.filter { entry in
            (query.isEmpty || entry.term.lowercased().contains(query) || entry.variants.contains { $0.lowercased().contains(query) })
                && (!state.onlySelected || lexiconStore.isSelected(entry))
        }
        if state.sortByFrequency {
            filtered.sort { $0.freq > $1.freq }
        }
        let shown = Array(filtered.prefix(Self.entryDisplayLimit))
        let maxFreq = max(1, base.map(\.freq).max() ?? 1)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
                TextField(t("搜索词条…", "Search terms…"), text: Binding(get: { state.searchText }, set: { state.searchText = $0 }))
                    .textFieldStyle(.plain)
                    .font(.caption)
                Toggle(t("只看已选", "Selected"), isOn: Binding(get: { state.onlySelected }, set: { state.onlySelected = $0 }))
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Toggle(t("按词频", "By freq"), isOn: Binding(get: { state.sortByFrequency }, set: { state.sortByFrequency = $0 }))
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)

            if nodeKey == nil {
                Text(t("在左侧选一个分类查看词条", "Pick a folder on the left to see its terms"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }

            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(shown) { entry in
                        entryRow(entry, maxFreq: maxFreq)
                    }
                    if filtered.count > shown.count {
                        Text(t("仅显示前 \(shown.count) 条，共 \(filtered.count) 条；可搜索缩小范围", "Showing \(shown.count) of \(filtered.count); search to narrow"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(6)
                    }
                }
            }
            .macOSInnerTextScrollGutter(leading: 4, trailing: 10)
        }
        .frame(width: 330)
    }

    private func entryRow(_ entry: LexiconEntry, maxFreq: Int) -> some View {
        let selected = lexiconStore.isSelected(entry)
        let pinned = lexiconStore.selection.pinned.contains(entry.id)
        let learnedVariants = lexiconStore.stats[entry.statsKey]?.learnedVariants ?? []
        let isLearned = entry.path == [LexiconStore.userRootKey, "learned"]

        return HStack(spacing: 6) {
            Button {
                lexiconStore.setEntry(entry, selected: !selected)
                onLexiconChanged()
            } label: {
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)

            Text(entry.term).font(.callout).lineLimit(1)
            if let target = entry.targets["*"] ?? entry.targets.values.first {
                Text("→ \(target)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if !(entry.variants + learnedVariants).isEmpty {
                Text(t("\((entry.variants + learnedVariants).count) 个错写", "\((entry.variants + learnedVariants).count) variants"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .help((entry.variants + learnedVariants).joined(separator: "、"))
            }
            Spacer(minLength: 4)
            if entry.freq > 0 {
                Text(Self.freqDots(entry.freq, max: maxFreq))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Button {
                lexiconStore.togglePin(entry)
                onLexiconChanged()
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .foregroundStyle(pinned ? Color.orange : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(t("钉住：保证进入前置名额", "Pin: always gets a front slot"))
            if isLearned {
                Button {
                    lexiconStore.removeLearned(entry)
                    onLexiconChanged()
                } label: {
                    Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
    }

    // MARK: - Presets & learning

    private var presetsAndLearningCard: some View {
        card(title: t("场景预设 · 纠错学习", "Scene presets · Learn corrections")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Menu {
                        if lexiconStore.presets.isEmpty {
                            Text(t("还没有预设", "No presets yet"))
                        }
                        ForEach(lexiconStore.presets) { preset in
                            Button(preset.name) {
                                lexiconStore.applyPreset(preset.id)
                                state.statusMessage = t("已切换到「\(preset.name)」", "Switched to \"\(preset.name)\"")
                                onLexiconChanged()
                            }
                        }
                        if !lexiconStore.presets.isEmpty {
                            Divider()
                            Menu(t("删除预设", "Delete preset")) {
                                ForEach(lexiconStore.presets) { preset in
                                    Button(preset.name, role: .destructive) { lexiconStore.deletePreset(preset.id) }
                                }
                            }
                        }
                    } label: {
                        Label(t("切换预设", "Apply preset"), systemImage: "square.stack.3d.up")
                    }
                    .fixedSize()

                    TextField(t("预设名（每周例会 / 心内科课程 / 某漫画系列）", "Preset name (e.g. Weekly sync)"), text: Binding(get: { state.newPresetName }, set: { state.newPresetName = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Button(t("保存当前勾选为预设", "Save selection")) {
                        let preset = lexiconStore.savePreset(named: state.newPresetName)
                        state.newPresetName = ""
                        state.statusMessage = t("已保存预设「\(preset.name)」", "Saved \"\(preset.name)\"")
                    }
                    .controlSize(.small)
                }

                HStack(spacing: 6) {
                    TextField(t("识别错的写法（如 温开杰）", "Wrong form (e.g. Kubemetes)"), text: Binding(get: { state.learnWrong }, set: { state.learnWrong = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                    TextField(t("正确写法（如 温凯杰）", "Correct form (e.g. Kubernetes)"), text: Binding(get: { state.learnRight }, set: { state.learnRight = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Button(t("记进词库", "Learn")) {
                        if let entry = lexiconStore.learnCorrection(wrong: state.learnWrong, right: state.learnRight) {
                            state.statusMessage = t("已学习：\(state.learnWrong) → \(entry.term)（下次直接纠正，排序上升）", "Learned: \(state.learnWrong) → \(entry.term)")
                            state.learnWrong = ""
                            state.learnRight = ""
                            onLexiconChanged()
                        }
                    }
                    .controlSize(.small)
                    .disabled(state.learnRight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Text(state.statusMessage ?? t("学到的错写会写进该词的 variants，所有模型的后置纠错都会用到；新词放进「我的词库 › 最近学习」。数据只存在本机。", "Learned wrong forms become variants used by every post-corrector; new terms go to My Lexicon › Recently Learned. Stored locally only."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Helpers

    private func card<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    static func checkboxSymbol(_ state: LexiconNodeState) -> String {
        switch state {
        case .all: "checkmark.square.fill"
        case .partial: "minus.square.fill"
        case .none: "square"
        }
    }

    static func freqDots(_ freq: Int, max: Int) -> String {
        let level = Int((log(Double(freq) + 1) / log(Double(max) + 1) * 4).rounded(.up))
        let filled = Swift.max(1, Swift.min(4, level))
        return String(repeating: "●", count: filled) + String(repeating: "○", count: 4 - filled)
    }
}
