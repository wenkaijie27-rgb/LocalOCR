import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

/// 词库源: an online catalog managed like the model manager — filters, search, preview before
/// installing, install from any GitHub link, update, uninstall (to the Trash, undoable), reveal.
extension LexiconBrowserView {
    var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            catalogCard
            linkInstallCard
            installedCustomCard
        }
    }

    private var filteredCatalog: [TermPackCatalogItem] {
        let query = state.sourceSearch.trimmingCharacters(in: .whitespaces).lowercased()
        return termPackManager.catalog.filter { item in
            (state.sourceCategory == .all || item.category == state.sourceCategory)
                && (state.sourceLanguage == "all" || item.language == state.sourceLanguage || (state.sourceLanguage != "zh-en" && item.language == "zh-en"))
                && (!state.sourceOnlyInstalled || termPackManager.isInstalled(item.id))
                && (!state.sourceOnlyLicensed || item.hasDeclaredLicense)
                && (query.isEmpty
                    || item.nameZH.lowercased().contains(query)
                    || item.nameEN.lowercased().contains(query)
                    || item.descriptionZH.lowercased().contains(query)
                    || item.sourceRepo.lowercased().contains(query))
        }
    }

    private var catalogCard: some View {
        let items = filteredCatalog
        let categories = TermPackCategory.allCases.filter { $0 != .custom }

        return card(title: t("词库源目录（在线更新，像模型管理一样：先预览再安装）", "Source catalog (updated online; preview before installing)")) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
                    TextField(t("搜索名称、说明或仓库…", "Search name, description or repo…"), text: Binding(get: { state.sourceSearch }, set: { state.sourceSearch = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                    Picker("", selection: Binding(get: { state.sourceLanguage }, set: { state.sourceLanguage = $0 })) {
                        Text(t("全部语言", "All languages")).tag("all")
                        Text(t("中文", "Chinese")).tag("zh")
                        Text(t("英文", "English")).tag("en")
                        Text(t("中英对照", "Bilingual")).tag("zh-en")
                    }
                    .labelsHidden()
                    .fixedSize()
                    Toggle(t("只看已安装", "Installed"), isOn: Binding(get: { state.sourceOnlyInstalled }, set: { state.sourceOnlyInstalled = $0 }))
                        .toggleStyle(.checkbox)
                    Toggle(t("只看有开源许可", "Licensed only"), isOn: Binding(get: { state.sourceOnlyLicensed }, set: { state.sourceOnlyLicensed = $0 }))
                        .toggleStyle(.checkbox)
                    Spacer()
                }
                .font(.caption)

                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(categories) { category in
                            let count = category == .all ? termPackManager.catalog.count : termPackManager.catalog.filter { $0.category == category }.count
                            Button {
                                state.sourceCategory = category
                            } label: {
                                Text("\(category.localizedTitle(lang)) \(count)")
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(state.sourceCategory == category ? Color.accentColor : Color.primary.opacity(0.06), in: Capsule())
                                    .foregroundStyle(state.sourceCategory == category ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .macOSInnerTextScrollGutter(trailing: 0)

                HStack(spacing: 8) {
                    Button {
                        Task { await termPackManager.refreshCatalog(useChinaMirror: settings.useHFMirror, lang: lang) }
                    } label: {
                        Label(termPackManager.isRefreshingCatalog ? t("更新中…", "Refreshing…") : t("更新目录", "Refresh catalog"), systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .disabled(termPackManager.isRefreshingCatalog)
                    Button {
                        termPackManager.checkForUpdates(useChinaMirror: settings.useHFMirror)
                    } label: {
                        Label(termPackManager.isCheckingUpdates ? t("检查中…", "Checking…") : t("检查已装来源的更新", "Check installed for updates"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .controlSize(.small)
                    .disabled(termPackManager.isCheckingUpdates || termPackManager.installedPacks.isEmpty)
                    Toggle(t("使用国内镜像下载", "Use China mirror"), isOn: $settings.useHFMirror)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    Spacer()
                    Button(t("打开来源文件夹", "Open sources folder")) { termPackManager.openTermPacksDirectory() }
                        .controlSize(.small)
                }
                if let message = termPackManager.catalogMessage ?? termPackManager.statusMessage {
                    Text(message).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let error = termPackManager.errorMessage {
                    Text(error).font(.caption2).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                Text(t("目录共 \(termPackManager.catalog.count) 个来源\(termPackManager.catalogUpdated.map { "，更新于 \($0)" } ?? "")；当前显示 \(items.count) 个。同一个词出现在多个来源时只算一次。", "\(termPackManager.catalog.count) sources\(termPackManager.catalogUpdated.map { ", updated \($0)" } ?? ""); showing \(items.count)."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                VStack(spacing: 6) {
                    ForEach(items) { item in
                        catalogRow(item)
                    }
                }
            }
        }
    }

    private func catalogRow(_ item: TermPackCatalogItem) -> some View {
        let installed = termPackManager.installedPack(for: item.id)
        let downloading = termPackManager.downloadingPackID == item.id
        let upgradable = termPackManager.upgradablePackIDs.contains(item.id)
        let previewing = termPackManager.previewingID == item.id
        let preview = termPackManager.preview.flatMap { $0.id == item.id ? $0 : nil }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: item.category.systemImage)
                    .foregroundStyle(.tint)
                    .frame(width: 18)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.localizedName(lang)).font(.callout.weight(.medium))
                        tag(item.localizedLanguage(lang))
                        tag(item.isFrequencyList ? t("词频表", "Frequency list") : t("词典", "Dictionary"))
                        if installed != nil {
                            tag(t("已安装", "Installed"), color: .green)
                        }
                        if upgradable {
                            tag(t("有更新", "Update"), color: .orange)
                        }
                    }
                    Text(item.localizedDescription(lang))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Text(t("约 \(compactCount(item.estimatedTermCount)) 词", "≈\(compactCount(item.estimatedTermCount)) terms"))
                        Text(item.estimatedSizeText)
                        Text(t("许可：\(item.license)", "License: \(item.license)"))
                            .foregroundStyle(item.hasDeclaredLicense ? Color.secondary : Color.orange)
                            .help(item.hasDeclaredLicense ? item.license : t("仓库没有声明开源许可：可以自己使用，不要再分发", "No license declared: personal use only, do not redistribute"))
                        Button(item.sourceRepo) {
                            if let url = URL(string: item.sourceURL) { NSWorkspace.shared.open(url) }
                        }
                        .buttonStyle(.link)
                        .lineLimit(1)
                        .help(item.sourceURL)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    if let installed {
                        Text(t("已装 \(installed.termCount.formatted()) 词 · \(installed.formattedSize) · \(installed.updatedAt.formatted(date: .abbreviated, time: .omitted))", "Installed \(installed.termCount.formatted()) terms · \(installed.formattedSize)"))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 5) {
                    if downloading {
                        ProgressView(value: min(1, max(0, termPackManager.downloadProgress)))
                            .frame(width: 90)
                    } else if let installed {
                        HStack(spacing: 6) {
                            if upgradable {
                                Button(t("更新", "Update")) { termPackManager.downloadPack(item, useChinaMirror: settings.useHFMirror) }
                                    .controlSize(.small)
                            }
                            Button(t("查看词条", "Browse")) { openInTree(installed) }
                                .controlSize(.small)
                            sourceMenu(installed)
                        }
                    } else {
                        HStack(spacing: 6) {
                            Button(previewing ? t("读取中…", "Loading…") : (preview == nil ? t("预览", "Preview") : t("收起", "Hide"))) {
                                if preview != nil {
                                    termPackManager.clearPreview()
                                } else {
                                    Task { await termPackManager.previewSource(item, useChinaMirror: settings.useHFMirror) }
                                }
                            }
                            .controlSize(.small)
                            .disabled(previewing)
                            Button(t("安装", "Install")) { termPackManager.downloadPack(item, useChinaMirror: settings.useHFMirror) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(termPackManager.downloadingPackID != nil)
                        }
                    }
                }
            }
            if let preview {
                VStack(alignment: .leading, spacing: 5) {
                    Text(t("实际共 \(preview.total.formatted()) 个词，前 \(preview.sample.count) 个：", "\(preview.total.formatted()) terms; first \(preview.sample.count):"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(preview.sample.joined(separator: "、"))
                        .font(.caption)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.isFrequencyList {
                        Text(t("这是词频表：安装后只默认勾选最专业的 \(LexiconStore.defaultInstallSelectionCap.formatted()) 个词，日常词不勾选。", "Frequency list: only the \(LexiconStore.defaultInstallSelectionCap.formatted()) most term-like words are checked by default."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func tag(_ text: String, color: Color = .secondary) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color == .secondary ? Color.secondary : color)
    }

    private func sourceMenu(_ pack: InstalledTermPack) -> some View {
        Menu {
            Toggle(t("参与领域词库", "Use in the lexicon"), isOn: Binding(
                get: { lexiconStore.isPackSelected(pack.id) },
                set: { lexiconStore.setPack(pack.id, selected: $0); onLexiconChanged() }
            ))
            Button(t("在 Finder 中显示", "Reveal in Finder")) { termPackManager.revealPackInFinder(id: pack.id) }
            Divider()
            Button(t("卸载…", "Uninstall…"), role: .destructive) {
                actions.confirm(
                    title: t("卸载「\(pack.name)」？", "Uninstall \"\(pack.name)\"?"),
                    message: t("词库文件（\(pack.termCount.formatted()) 词）会移到废纸篓，它在 ④ 里的勾选和钉住也会清掉。可以撤销。", "The file (\(pack.termCount.formatted()) terms) goes to the Trash and its checks and pins are cleared. You can undo."),
                    confirmTitle: t("卸载", "Uninstall")
                ) {
                    let before = lexiconStore.selection
                    if let deletion = termPackManager.uninstallPack(id: pack.id) {
                        actions.offerUndo(UndoableDeletion(message: deletion.message) {
                            let ok = deletion.undo()
                            if ok {
                                lexiconStore.ensureFresh()
                                lexiconStore.replaceSelection(before)
                            }
                            return ok
                        })
                    }
                    onLexiconChanged()
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func openInTree(_ pack: InstalledTermPack) {
        lexiconStore.ensureFresh()
        let packKey = lexiconStore.tree.nodes.values.first { $0.path.last == "pack:\(pack.id)" }
        if let packKey {
            var path: [String] = []
            for depth in 1...packKey.path.count {
                path.append(LexiconSelection.nodeKey(Array(packKey.path.prefix(depth))))
            }
            state.columnPath = path
        }
        state.page = 0
        state.section = .tree
    }

    private var linkInstallCard: some View {
        card(title: t("从链接安装（任何 GitHub 文件或网址）", "Install from a link (any GitHub file or URL)")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    TextField("https://github.com/…/terms.txt", text: Binding(get: { state.linkURL }, set: { state.linkURL = $0 }))
                        .textFieldStyle(.roundedBorder)
                    TextField(t("名称（可选）", "Name (optional)"), text: Binding(get: { state.linkName }, set: { state.linkName = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                    Picker("", selection: Binding(get: { state.linkCategory }, set: { state.linkCategory = $0 })) {
                        ForEach(TermPackCategory.downloadableAndCustomCases) { category in
                            Text(category.localizedTitle(lang)).tag(category)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button(t("安装", "Install")) {
                        let link = state.linkURL
                        let name = state.linkName
                        Task {
                            await termPackManager.installFromLink(link, name: name, category: state.linkCategory, useChinaMirror: settings.useHFMirror)
                            if termPackManager.errorMessage == nil {
                                state.linkURL = ""
                                state.linkName = ""
                            }
                        }
                    }
                    .controlSize(.small)
                    .disabled(state.linkURL.trimmingCharacters(in: .whitespaces).isEmpty || termPackManager.downloadingPackID != nil)
                }
                Text(t("支持 GitHub 的 blob 链接（会自动换成原始文件地址）、rime 词典（.dict.yaml）、THUOCL 词频表、每行一个词的 .txt 和 CSV。", "GitHub blob links (converted to raw), rime .dict.yaml, THUOCL lists, one-term-per-line .txt and CSV."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(t("从文件导入…", "Import file…")) { importSourceFile() }
                        .controlSize(.small)
                    Button(state.showPasteComposer ? t("收起粘贴框", "Hide paste box") : t("粘贴一段词…", "Paste terms…")) {
                        state.showPasteComposer.toggle()
                    }
                    .controlSize(.small)
                }
                if state.showPasteComposer {
                    TextField(t("名称", "Name"), text: Binding(get: { state.pasteName }, set: { state.pasteName = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)
                    TextEditor(text: Binding(get: { state.pasteContent }, set: { state.pasteContent = $0 }))
                        .font(.system(size: 12))
                        .frame(height: 80)
                        .padding(5)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                    Button(t("创建", "Create")) {
                        do {
                            try termPackManager.importFromPastedText(state.pasteContent, customName: state.pasteName, category: .custom)
                            state.pasteContent = ""
                            state.pasteName = ""
                            state.showPasteComposer = false
                        } catch {
                            actions.note(error.localizedDescription)
                        }
                    }
                    .controlSize(.small)
                    .disabled(state.pasteContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var installedCustomCard: some View {
        let extra = termPackManager.installedPacks.filter { pack in termPackManager.catalogItem(for: pack.id) == nil }
        return Group {
            if !extra.isEmpty {
                card(title: t("你自己装的来源（不在目录里）", "Sources you added (not in the catalog)")) {
                    VStack(spacing: 5) {
                        ForEach(extra) { pack in
                            HStack(spacing: 8) {
                                Image(systemName: pack.category.systemImage).foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pack.name).font(.callout)
                                    Text("\(pack.termCount.formatted()) \(t("词", "terms")) · \(pack.formattedSize) · \(pack.sourceRepo)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button(t("查看词条", "Browse")) { openInTree(pack) }
                                    .controlSize(.small)
                                sourceMenu(pack)
                            }
                            .padding(8)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
    }

    private func importSourceFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .commaSeparatedText, .tabSeparatedText, .yaml, .json]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            do {
                try termPackManager.importFromFile(url: url)
            } catch {
                actions.note(error.localizedDescription)
            }
        }
    }
}
