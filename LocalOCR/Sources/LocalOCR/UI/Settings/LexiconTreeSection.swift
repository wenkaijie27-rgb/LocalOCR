import AppKit
import LocalOCRCore
import SwiftUI

/// ④ 已选词 · 词库树: column browser with bulk-selection tools and paging, built for folders of 20k words.
extension LexiconBrowserView {
    var treeSection: some View {
        let tree = lexiconStore.tree
        var columns: [(parent: String?, nodes: [LexiconTreeNode])] = [(nil, tree.children(of: nil))]
        for key in state.columnPath {
            let kids = tree.children(of: key)
            if kids.isEmpty { break }
            columns.append((key, kids))
        }
        let leafKey = state.columnPath.last

        return VStack(alignment: .leading, spacing: 12) {
            card(title: t("常用领域词：只勾你需要的文件夹；放不进提示的勾选词，会在识别完以后用来自动纠错", "Domain terms: check only the folders you need; checked terms that don't fit in front are used to correct the output")) {
                VStack(alignment: .leading, spacing: 8) {
                    if tree.entries.isEmpty {
                        HStack(spacing: 8) {
                            Text(t("还没有词：先到「词库源」安装一个来源，或在「我的词库」新建自己的词表。", "No terms yet: install a source or create your own table."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(t("去词库源", "Term sources")) { state.section = .sources }
                                .controlSize(.small)
                        }
                    }
                    if !state.columnPath.isEmpty {
                        treeBreadcrumb(tree)
                    }
                    HStack(alignment: .top, spacing: 0) {
                        // Every level stays in one horizontal strip: swipe with two fingers on the
                        // trackpad (or shift-scroll) to look back up the tree; opening a folder slides
                        // the strip so the new column is in view. ← → ↑ ↓ and space work too.
                        ScrollViewReader { proxy in
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: 0) {
                                    ForEach(Array(columns.enumerated()), id: \.offset) { depth, column in
                                        nodeColumn(column.nodes, depth: depth)
                                            .id("column-\(depth)")
                                        Divider()
                                    }
                                }
                            }
                            .scrollIndicators(.visible)
                            .macOSInnerTextScrollGutter(trailing: 0)
                            .frame(maxWidth: CGFloat(columns.count) * 211)
                            .onChange(of: state.columnPath) { _, _ in
                                withAnimation(.easeOut(duration: 0.22)) {
                                    proxy.scrollTo("column-\(columns.count - 1)", anchor: .trailing)
                                }
                            }
                        }
                        .focusable()
                        .focusEffectDisabled()
                        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .space]) { press in
                            handleTreeKey(press.key, tree: tree) ? .handled : .ignored
                        }
                        entryColumn(nodeKey: leafKey)
                            .frame(minWidth: 380, maxWidth: .infinity)
                    }
                    .frame(height: 420)

                    HStack(spacing: 10) {
                        Text(t("已选 \(lexiconStore.selectedCount().formatted()) / \(tree.entries.count.formatted()) 词 · 钉住 \(lexiconStore.selection.pinned.count)", "Selected \(lexiconStore.selectedCount().formatted()) / \(tree.entries.count.formatted()) · Pinned \(lexiconStore.selection.pinned.count)"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }
            termnessCard
        }
    }

    /// Keyboard browsing like a Finder column view: ↑ ↓ move within a column, → opens, ← goes back,
    /// space checks or clears the highlighted folder.
    private func handleTreeKey(_ key: KeyEquivalent, tree: LexiconTree) -> Bool {
        var path = state.columnPath
        let parent = path.count >= 2 ? path[path.count - 2] : nil
        let siblings = tree.children(of: path.isEmpty ? nil : parent)
        switch key {
        case .downArrow, .upArrow:
            guard !siblings.isEmpty else { return false }
            let index = path.last.flatMap { last in siblings.firstIndex { $0.id == last } }
            let step = key == .downArrow ? 1 : -1
            let next = index.map { min(max(0, $0 + step), siblings.count - 1) } ?? 0
            if path.isEmpty { path = [siblings[next].id] } else { path[path.count - 1] = siblings[next].id }
        case .rightArrow:
            guard let first = tree.children(of: path.last).first else { return false }
            path.append(first.id)
        case .leftArrow:
            guard path.count > 1 else { return false }
            path.removeLast()
        case .space:
            guard let last = path.last, let node = tree.node(last) else { return false }
            lexiconStore.setNode(node.path, selected: lexiconStore.state(ofNode: node.id) != .all)
            onLexiconChanged()
            return true
        default:
            return false
        }
        state.columnPath = path
        state.page = 0
        state.anchorEntryID = nil
        return true
    }

    private func treeBreadcrumb(_ tree: LexiconTree) -> some View {
        HStack(spacing: 4) {
            Button(t("全部", "All")) { state.columnPath = []; state.page = 0 }
                .buttonStyle(.link)
            ForEach(Array(state.columnPath.enumerated()), id: \.offset) { index, key in
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                Button(tree.node(key)?.name ?? key) {
                    state.columnPath = Array(state.columnPath.prefix(index + 1))
                    state.page = 0
                }
                .buttonStyle(.link)
                .lineLimit(1)
            }
            Spacer()
        }
        .font(.caption)
    }

    private var termnessCard: some View {
        card(title: t("专业程度：自动把「精神、医院、检查」这类日常词排除在外", "Termness: leave everyday words such as 医院 or 检查 out")) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(t("日常词门槛", "Everyday-word threshold")).font(.callout)
                    Slider(value: Binding(get: { state.termnessDraft }, set: { state.termnessDraft = ($0 * 20).rounded() / 20 }), in: 0...0.9)
                        .frame(maxWidth: 260)
                    Text(String(format: "%.2f", state.termnessDraft)).font(.callout.monospacedDigit())
                    Button(t("设为默认", "Use as default")) {
                        lexiconStore.setTermnessThreshold(state.termnessDraft)
                        actions.note(t("新装的词库源会按这个门槛默认勾选", "New sources will be checked with this threshold"))
                    }
                    .controlSize(.small)
                    .disabled(abs(state.termnessDraft - lexiconStore.termnessThreshold) < 0.001)
                }
                Text(t("每个词按它在日常中文里有多常见打分（0 = 最日常，1 = 只在专业里出现；参考 jieba 通用词频表的前 4 万词）。新装的来源只默认勾选分数高于门槛的词；词频表类来源（如 THUOCL）还只勾最专业的前 \(LexiconStore.defaultInstallSelectionCap.formatted()) 个。所有被筛掉的词都还在，随时可以在上面的工具栏里重新勾选。", "Each word is scored by how common it is in everyday Chinese (0 = everyday, 1 = specialist only). New sources only check words above the threshold; frequency lists also only the top \(LexiconStore.defaultInstallSelectionCap.formatted())."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
        .frame(width: 210)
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
            .help(t("全选 / 取消整个「\(node.name)」", "Select / clear all of \"\(node.name)\""))

            Text(node.name)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(node.name)
            Spacer(minLength: 4)
            Text("\(compactCount(counts.selected))/\(compactCount(counts.total))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .help(t("已选 \(counts.selected.formatted()) / 共 \(counts.total.formatted())", "\(counts.selected.formatted()) of \(counts.total.formatted()) selected"))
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
        .contextMenu {
            Button(t("勾选整个「\(node.name)」", "Check all of \"\(node.name)\"")) {
                lexiconStore.setNode(node.path, selected: true)
                onLexiconChanged()
            }
            .disabled(nodeState == .all)
            Button(t("取消勾选整个「\(node.name)」", "Clear all of \"\(node.name)\"")) {
                lexiconStore.setNode(node.path, selected: false)
                onLexiconChanged()
            }
            .disabled(nodeState == .none)
            Divider()
            Button(t("拷贝名称", "Copy name")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(node.name, forType: .string)
            }
        }
        .onTapGesture {
            var next = Array(state.columnPath.prefix(depth))
            next.append(node.id)
            state.columnPath = next
            state.page = 0
            state.anchorEntryID = nil
        }
    }

    /// Entries of the open folder after search / filters / sorting (all pages).
    func filteredEntries(nodeKey: String?) -> [LexiconEntry] {
        guard let nodeKey else { return [] }
        let base = lexiconStore.tree.entries(in: nodeKey, recursive: true)
        let query = state.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let threshold = lexiconStore.termnessThreshold
        var filtered = base.filter { entry in
            (query.isEmpty || entry.term.lowercased().contains(query) || entry.variants.contains { $0.lowercased().contains(query) })
                && (!state.onlySelected || lexiconStore.isSelected(entry))
                && (!state.hideCommonWords || entry.termness >= threshold)
        }
        switch state.sortMode {
        case .score:
            filtered.sort { ($0.termness * log(2 + Double($0.freq)) * max(0.1, $0.weight)) > ($1.termness * log(2 + Double($1.freq)) * max(0.1, $1.weight)) }
        case .termness:
            filtered.sort { $0.termness == $1.termness ? $0.freq > $1.freq : $0.termness > $1.termness }
        case .frequency:
            filtered.sort { $0.freq > $1.freq }
        case .name:
            filtered.sort { $0.term.localizedStandardCompare($1.term) == .orderedAscending }
        }
        return filtered
    }

    private func entryColumn(nodeKey: String?) -> some View {
        let filtered = filteredEntries(nodeKey: nodeKey)
        let total = filtered.count
        let pageCount = max(1, (total + Self.pageSize - 1) / Self.pageSize)
        let page = min(state.page, pageCount - 1)
        let start = page * Self.pageSize
        let shown = total == 0 ? [] : Array(filtered[start..<min(total, start + Self.pageSize)])
        let maxFreq = max(1, filtered.map(\.freq).max() ?? 1)
        let hasQuery = !state.searchText.trimmingCharacters(in: .whitespaces).isEmpty
        let folderPath = nodeKey.flatMap { lexiconStore.tree.node($0)?.path }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
                TextField(t("搜索词条…", "Search terms…"), text: Binding(get: { state.searchText }, set: { state.searchText = $0; state.page = 0 }))
                    .textFieldStyle(.plain)
                    .font(.caption)
                Picker("", selection: Binding(get: { state.sortMode }, set: { state.sortMode = $0; state.page = 0 })) {
                    ForEach(LexiconSortMode.allCases) { mode in
                        Text(mode.title(lang)).tag(mode)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)

            HStack(spacing: 10) {
                Toggle(t("只看已选", "Selected only"), isOn: Binding(get: { state.onlySelected }, set: { state.onlySelected = $0; state.page = 0 }))
                    .toggleStyle(.checkbox)
                Toggle(t("隐藏日常词", "Hide everyday words"), isOn: Binding(get: { state.hideCommonWords }, set: { state.hideCommonWords = $0; state.page = 0 }))
                    .toggleStyle(.checkbox)
                Spacer()
            }
            .font(.caption)
            .padding(.horizontal, 8)

            if nodeKey != nil {
                bulkToolbar(filtered: filtered, folderPath: folderPath, hasQuery: hasQuery)
                    .padding(.horizontal, 8)
            }

            if nodeKey == nil {
                Text(t("在左边选一个分类查看词条", "Pick a folder on the left to see its terms"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }

            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(shown) { entry in
                        entryRow(entry, maxFreq: maxFreq, visible: filtered)
                    }
                }
            }
            .macOSInnerTextScrollGutter(leading: 4, trailing: 10)

            if nodeKey != nil {
                HStack(spacing: 8) {
                    Text(total == 0
                         ? t("没有符合条件的词", "No matching terms")
                         : t("共 \(total.formatted()) 个，当前 \((start + 1).formatted())–\((start + shown.count).formatted())", "\(total.formatted()) terms, showing \((start + 1).formatted())–\((start + shown.count).formatted())"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        state.page = max(0, page - 1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(page == 0)
                    Text("\(page + 1) / \(pageCount)").font(.caption2.monospacedDigit())
                    Button {
                        state.page = min(pageCount - 1, page + 1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(page >= pageCount - 1)
                }
                .controlSize(.small)
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }
        }
        .background {
            // ⌘A checks everything the filters show (all pages); inside a text field it still selects text.
            Button("") {
                if let editor = NSApp.keyWindow?.firstResponder as? NSText {
                    editor.selectAll(nil)
                    return
                }
                guard !filtered.isEmpty else { return }
                lexiconStore.setEntries(filtered, selected: true)
                onLexiconChanged()
            }
            .keyboardShortcut("a", modifiers: .command)
            .opacity(0)
            .allowsHitTesting(false)
        }
    }

    private func bulkToolbar(filtered: [LexiconEntry], folderPath: [String]?, hasQuery: Bool) -> some View {
        let filtersActive = hasQuery || state.onlySelected || state.hideCommonWords
        return HStack(spacing: 6) {
            Button(filtersActive ? t("勾选结果", "Check results") : t("全选", "All")) {
                bulk(filtered, selected: true, label: filtersActive ? t("勾选了筛选结果", "Checked results") : t("全选", "Checked all"))
            }
            .help(t("勾选当前筛选出的全部 \(filtered.count.formatted()) 个词（所有页，快捷键 ⌘A）", "Check all \(filtered.count.formatted()) shown terms (all pages, ⌘A)"))
            Button(t("全不选", "None")) {
                bulk(filtered, selected: false, label: t("取消勾选", "Unchecked"))
            }
            Button(t("反选", "Invert")) {
                let before = lexiconStore.selection
                lexiconStore.invertEntries(filtered)
                onLexiconChanged()
                offerSelectionUndo(before, message: t("已反选 \(filtered.count.formatted()) 个词", "Inverted \(filtered.count.formatted())"))
            }
            if let folderPath {
                Button(t("按专业程度勾选", "Check by termness")) {
                    let before = lexiconStore.selection
                    let result = lexiconStore.selectByTermness(in: folderPath, threshold: lexiconStore.termnessThreshold)
                    onLexiconChanged()
                    offerSelectionUndo(before, message: t("勾选了 \(result.selected.formatted()) 个专业词，排除 \(result.cleared.formatted()) 个日常词", "Checked \(result.selected.formatted()), left out \(result.cleared.formatted())"))
                }
                .help(t("整个文件夹只勾选专业程度 ≥ \(String(format: "%.2f", lexiconStore.termnessThreshold)) 的词", "Check only words with termness ≥ \(String(format: "%.2f", lexiconStore.termnessThreshold))"))
            }
            Spacer()
            Text(t("按住 ⇧ 点选可连选", "⇧-click selects a range"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .controlSize(.small)
        .font(.caption)
    }

    private func bulk(_ entries: [LexiconEntry], selected: Bool, label: String) {
        guard !entries.isEmpty else { return }
        let before = lexiconStore.selection
        lexiconStore.setEntries(entries, selected: selected)
        onLexiconChanged()
        offerSelectionUndo(before, message: t("\(label) \(entries.count.formatted()) 个词", "\(label) \(entries.count.formatted())"))
    }

    private func offerSelectionUndo(_ before: LexiconSelection, message: String) {
        actions.offerUndo(UndoableDeletion(message: message) {
            lexiconStore.replaceSelection(before)
            onLexiconChanged()
            return true
        })
    }

    private func entryRow(_ entry: LexiconEntry, maxFreq: Int, visible: [LexiconEntry]) -> some View {
        let selected = lexiconStore.isSelected(entry)
        let pinned = lexiconStore.selection.pinned.contains(entry.id)
        let learnedVariants = lexiconStore.stats[entry.statsKey]?.learnedVariants ?? []
        let sources = lexiconStore.sourceCount(of: entry)
        let common = entry.termness < lexiconStore.termnessThreshold

        return HStack(spacing: 6) {
            Image(systemName: selected ? "checkmark.square.fill" : "square")
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .contentShape(Rectangle())
                .onTapGesture { toggleEntry(entry, visible: visible) }

            Text(entry.term)
                .font(.callout)
                .lineLimit(1)
                .foregroundStyle(common ? Color.secondary : Color.primary)
                .onTapGesture { toggleEntry(entry, visible: visible) }
            if let target = entry.target(for: settings.translationTargetLang.rawValue) ?? entry.targets["en"] ?? entry.targets.values.first {
                Text("→ \(target)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if common {
                Text(t("日常词", "everyday"))
                    .font(.caption2)
                    .padding(.horizontal, 4)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                    .foregroundStyle(.secondary)
                    .help(t("专业程度 \(String(format: "%.2f", entry.termness))，低于门槛", "Termness \(String(format: "%.2f", entry.termness)), below the threshold"))
            }
            if sources > 1 {
                Text(t("\(sources) 个来源", "\(sources) sources"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .help(t("这个词在 \(sources) 个已安装的来源里都有，合并显示一次", "Present in \(sources) installed sources, shown once"))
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
                    .help(t("词频 \(entry.freq.formatted())", "Frequency \(entry.freq.formatted())"))
            }
            Button {
                lexiconStore.togglePin(entry)
                onLexiconChanged()
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .foregroundStyle(pinned ? Color.orange : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(t("钉住：每次都放进提示里", "Pin: always in front"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(state.anchorEntryID == entry.id ? Color.accentColor.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .contextMenu {
            Button(selected ? t("取消勾选", "Uncheck") : t("勾选", "Check")) {
                lexiconStore.setEntry(entry, selected: !selected)
                onLexiconChanged()
            }
            Button(pinned ? t("取消钉住", "Unpin") : t("钉住（每次都放进提示里）", "Pin (always in front)")) {
                lexiconStore.togglePin(entry)
                onLexiconChanged()
            }
            Divider()
            Button(t("拷贝「\(entry.term)」", "Copy \"\(entry.term)\"")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.term, forType: .string)
            }
            Button(t("加到这次用的词", "Add to this job's terms")) {
                var items = SessionTermsCodec.parse(settings.subtitleCustomHotwords)
                if !items.contains(where: { $0.canonical == entry.term }) { items.append(.term(entry.term)) }
                settings.subtitleCustomHotwords = SessionTermsCodec.serialize(items)
            }
        }
    }

    /// Click toggles one entry; ⇧-click sets every visible entry between the last click and this one.
    private func toggleEntry(_ entry: LexiconEntry, visible: [LexiconEntry]) {
        let target = !lexiconStore.isSelected(entry)
        if NSEvent.modifierFlags.contains(.shift),
           let anchor = state.anchorEntryID,
           let from = visible.firstIndex(where: { $0.id == anchor }),
           let to = visible.firstIndex(where: { $0.id == entry.id }) {
            let range = visible[min(from, to)...max(from, to)]
            lexiconStore.setEntries(Array(range), selected: target)
        } else {
            lexiconStore.setEntry(entry, selected: target)
        }
        state.anchorEntryID = entry.id
        onLexiconChanged()
    }

    static func freqDots(_ freq: Int, max: Int) -> String {
        let level = Int((log(Double(freq) + 1) / log(Double(max) + 1) * 4).rounded(.up))
        let filled = Swift.max(1, Swift.min(4, level))
        return String(repeating: "●", count: filled) + String(repeating: "○", count: 4 - filled)
    }
}
