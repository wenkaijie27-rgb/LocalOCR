import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

/// 词库源: an online catalog managed like the model manager — filters, search, preview before
/// installing, install from any GitHub link, update, uninstall (to the Trash, undoable), reveal.
extension LexiconBrowserView {
    var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sourceFilterCard
            curatedCard
            officialDownloadsCard
            catalogCard
            linkInstallCard
            installedCustomCard
        }
    }

    // MARK: - Filters

    var preferredSourceLanguages: [String] {
        TermPackCatalog.preferredLanguages(
            appLanguage: lang,
            subtitle: settings.subtitleLanguage.rawValue,
            translationTarget: settings.translationTargetLang.rawValue
        )
    }

    private var activeSourceLanguages: Set<String> {
        state.sourceLanguages ?? Set(preferredSourceLanguages)
    }

    private func languageMatches(_ code: String) -> Bool {
        let active = activeSourceLanguages
        if code == "zh-en" { return active.contains("zh") || active.contains("en") }
        return active.contains(code)
    }

    private func matchesFilters(_ item: TermPackCatalogItem) -> Bool {
        let query = state.sourceSearch.trimmingCharacters(in: .whitespaces).lowercased()
        return (state.sourceCategory == .all || item.category == state.sourceCategory)
            && languageMatches(item.language)
            && (!state.sourceOnlyInstalled || termPackManager.isInstalled(item.id))
            && (!state.sourceOnlyLicensed || item.hasDeclaredLicense)
            && (query.isEmpty
                || item.nameZH.lowercased().contains(query)
                || item.nameEN.lowercased().contains(query)
                || item.descriptionZH.lowercased().contains(query)
                || item.sourceRepo.lowercased().contains(query)
                || item.folders.contains { $0.path.lowercased().contains(query) })
    }

    private var filteredCatalog: [TermPackCatalogItem] {
        termPackManager.catalog.filter { !$0.isCurated && matchesFilters($0) }
    }

    private var sourceFilterCard: some View {
        let categories = TermPackCategory.allCases.filter { $0 != .custom }
        let preferred = preferredSourceLanguages
        return card(title: t("筛选", "Filter")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
                    TextField(t("搜索名称、说明、文件夹或仓库…", "Search name, description, folder or repo…"), text: Binding(get: { state.sourceSearch }, set: { state.sourceSearch = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                    Toggle(t("只看已安装", "Installed"), isOn: Binding(get: { state.sourceOnlyInstalled }, set: { state.sourceOnlyInstalled = $0 }))
                        .toggleStyle(.checkbox)
                    Toggle(t("只看有开源许可", "Licensed only"), isOn: Binding(get: { state.sourceOnlyLicensed }, set: { state.sourceOnlyLicensed = $0 }))
                        .toggleStyle(.checkbox)
                    Spacer()
                }
                .font(.caption)

                HStack(spacing: 8) {
                    Text(t("语言", "Language")).font(.caption).foregroundStyle(.secondary)
                    ForEach(TermPackCatalog.languageOrder, id: \.self) { code in
                        let on = activeSourceLanguages.contains(code)
                        filterChip(TermPackCatalog.languageName(code, lang), on: on) {
                            var next = activeSourceLanguages
                            if on { next.remove(code) } else { next.insert(code) }
                            state.sourceLanguages = next
                        }
                    }
                    if state.sourceLanguages != nil {
                        Button(t("恢复", "Reset")) { state.sourceLanguages = nil }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
                HStack(spacing: DS.Space.xs) {
                    HelpText(t("默认只显示你用到的语言", "Shows the languages you use by default"))
                    InfoButton(t("默认语言来自界面语言、视频字幕语言和翻译目标语言，现在是\(preferred.map { TermPackCatalog.languageName($0, lang) }.joined(separator: "、"))。语音转写、截图识别和翻译模型都支持这 10 种语言。", "Defaults come from the app, subtitle and translation languages: \(preferred.map { TermPackCatalog.languageName($0, lang) }.joined(separator: ", ")). All models handle these 10 languages."))
                }

                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(categories) { category in
                            filterChip(category.localizedTitle(lang), on: state.sourceCategory == category) {
                                state.sourceCategory = category
                            }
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
                        Label(termPackManager.isCheckingUpdates ? t("检查中…", "Checking…") : t("检查已装词库的更新", "Check installed for updates"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .controlSize(.small)
                    .disabled(termPackManager.isCheckingUpdates || termPackManager.installedPacks.isEmpty)
                    Toggle(t("使用国内镜像下载", "Use China mirror"), isOn: $settings.useHFMirror)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    Spacer()
                    Button(t("打开词库文件夹", "Open folder")) { termPackManager.openTermPacksDirectory() }
                        .controlSize(.small)
                }
                if let message = termPackManager.catalogMessage ?? termPackManager.statusMessage {
                    Text(message).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let error = termPackManager.errorMessage {
                    Text(error).font(.caption2).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func filterChip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(on ? LexiconPalette.slate.opacity(0.22) : Color.primary.opacity(0.05), in: Capsule())
                .overlay(Capsule().strokeBorder(on ? LexiconPalette.slate.opacity(0.55) : Color.clear, lineWidth: 1))
                .foregroundStyle(on ? Color.primary : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Curated trees (LocalOCR-Lexicons)

    private var curatedDomains: [(domain: String, items: [TermPackCatalogItem])] {
        var order: [String] = []
        var groups: [String: [TermPackCatalogItem]] = [:]
        for item in termPackManager.catalog where item.isCurated {
            let key = item.domain ?? item.id
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(item)
        }
        return order.compactMap { key in
            let all = groups[key] ?? []
            guard all.contains(where: matchesFilters) else { return nil }
            return (key, all)
        }
    }

    private var curatedCard: some View {
        let domains = curatedDomains
        return card(title: t("LocalOCR 整理的分层词库", "Curated layered lexicons"), info: t("按领域分好文件夹的词库，每种语言单独安装，来自 Wikidata 和 Disease Ontology（CC0）。装好后一个词都不勾，在常用领域词里只勾你需要的文件夹。更新来自 GitHub 仓库 LocalOCR-Lexicons，不用等 App 更新。", "Lexicons sorted into folders, one install per language, from Wikidata and the Disease Ontology (CC0). Nothing is checked after install; check only the folders you need. Updates come from the LocalOCR-Lexicons repository, independent of app releases.")) {
            VStack(alignment: .leading, spacing: 8) {
                if domains.isEmpty {
                    emptyNote(t("没有符合筛选的分层词库。点「更新目录」获取最新目录，或放宽语言和分类。", "No curated lexicon matches the filters. Refresh the catalog or widen the filters."))
                }
                ForEach(domains, id: \.domain) { group in
                    curatedDomainRow(group.domain, items: group.items)
                }
                Button(TermPackCatalog.curatedRepoURL.replacingOccurrences(of: "https://", with: "")) {
                    if let url = URL(string: TermPackCatalog.curatedRepoURL) { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(.link)
                .font(.caption2)
            }
        }
    }

    private func domainTitle(_ item: TermPackCatalogItem) -> String {
        let name = item.localizedName(lang)
        return name.components(separatedBy: " · ").first ?? name
    }

    /// Top folders of a tree with their term counts, merged from `folders` (`疾病 › 心血管疾病`).
    private func topFolders(_ item: TermPackCatalogItem) -> [(String, Int)] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for folder in item.folders {
            let top = folder.path.components(separatedBy: " › ").first ?? folder.path
            if counts[top] == nil { order.append(top) }
            counts[top, default: 0] += folder.count
        }
        return order.map { ($0, counts[$0] ?? 0) }
    }

    private func curatedDomainRow(_ domain: String, items: [TermPackCatalogItem]) -> some View {
        let shownLanguages = items.filter { languageMatches($0.language) }
        let reference = items.first { $0.language == (lang == .en ? "en" : "zh") } ?? items[0]
        let expanded = state.expandedDomain == domain
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: reference.category.systemImage)
                    .foregroundStyle(LexiconPalette.slate)
                    .frame(width: 18)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(domainTitle(reference)).font(.callout.weight(.medium))
                        tag(t("分层", "Folders"), color: LexiconPalette.slate)
                        tag(t("许可：\(reference.license)", "License: \(reference.license)"))
                    }
                    Text(reference.localizedDescription(lang))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Button(expanded ? t("收起文件夹", "Hide folders") : t("看文件夹", "Show folders")) {
                    state.expandedDomain = expanded ? nil : domain
                }
                .controlSize(.small)
            }
            WrappingFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                ForEach(topFolders(reference), id: \.0) { folder in
                    Text("\(folder.0) \(compactCount(folder.1))")
                        .font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 24)
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(reference.folders, id: \.path) { folder in
                        HStack {
                            Text(folder.path).font(.caption)
                            Spacer()
                            Text(compactCount(folder.count)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(8)
                .padding(.leading, 24)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
            }
            VStack(spacing: 4) {
                ForEach(shownLanguages) { item in
                    curatedLanguageRow(item)
                }
            }
            .padding(.leading, 24)
            if shownLanguages.count < items.count {
                Text(t("另有 \(items.count - shownLanguages.count) 种语言没显示（在上面的语言筛选里打开）。", "\(items.count - shownLanguages.count) more languages hidden by the language filter."))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 24)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func curatedLanguageRow(_ item: TermPackCatalogItem) -> some View {
        let installed = termPackManager.installedPack(for: item.id)
        let downloading = termPackManager.downloadingPackID == item.id
        let upgradable = termPackManager.upgradablePackIDs.contains(item.id)
        return HStack(spacing: 8) {
            Text(item.localizedLanguage(lang)).font(.callout).frame(width: 74, alignment: .leading)
            Text(t("\(item.estimatedTermCount.formatted()) 个词 · \(item.estimatedSizeText)", "\(item.estimatedTermCount.formatted()) terms · \(item.estimatedSizeText)"))
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let installed {
                let selected = lexiconStore.selectedCount(inPack: installed.id)
                tag(selected == 0 ? t("已安装 · 还没勾选", "Installed · nothing checked") : t("已安装 · 勾选了 \(selected.formatted()) 个", "Installed · \(selected.formatted()) checked"),
                    color: selected == 0 ? LexiconPalette.ochre : LexiconPalette.slate)
            }
            if upgradable { tag(t("有更新", "Update"), color: LexiconPalette.ochre) }
            Spacer()
            if downloading {
                ProgressView(value: min(1, max(0, termPackManager.downloadProgress))).frame(width: 90)
            } else if let installed {
                if upgradable {
                    Button(t("更新", "Update")) { termPackManager.downloadPack(item, useChinaMirror: settings.useHFMirror) }
                        .controlSize(.small)
                }
                Button(t("去勾选文件夹", "Choose folders")) { openInTree(installed) }
                    .controlSize(.small)
                sourceMenu(installed)
            } else {
                Button(t("安装", "Install")) { termPackManager.downloadPack(item, useChinaMirror: settings.useHFMirror) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(termPackManager.downloadingPackID != nil)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Official sources downloaded on this Mac

    private var officialDownloadsCard: some View {
        let mesh = termPackManager.installedPack(for: TermPackManager.meshPackID)
        let busy = termPackManager.downloadingPackID == TermPackManager.meshPackID
        return card(title: t("从官方网站下载到本机", "Download from the official site"), info: t("这些来源的许可不允许转发，所以由你的 Mac 直接从官方地址下载，再在本机整理成分层词库，只供自己使用。", "These sources may not be redistributed, so your Mac downloads them from the official address and builds the lexicon locally, for your own use.")) {
            VStack(alignment: .leading, spacing: 8) {
                officialRow(
                    icon: "cross.case.fill",
                    title: t("MeSH 医学主题词（英文）", "MeSH (English)"),
                    detail: t("约 3 万个英文主题词，下载约 300 MB", "About 30,000 English headings, ~300 MB download"),
                    info: t("美国国家医学图书馆的主题词表，按解剖、疾病、药物、检查与治疗等分好文件夹，同义词会用来纠错。下载完在本机整理，只留下词表。", "The US National Library of Medicine's subject headings, in folders (anatomy, diseases, drugs, techniques…); entry terms feed correction. Built on this Mac; only the word list is kept."),
                    status: mesh.map { t("已生成 \($0.termCount.formatted()) 个词 · \($0.updatedAt.formatted(date: .abbreviated, time: .omitted))", "Built \($0.termCount.formatted()) terms") }
                ) {
                    if busy {
                        ProgressView().controlSize(.small)
                    } else if let mesh {
                        Button(t("去勾选文件夹", "Choose folders")) { openInTree(mesh) }.controlSize(.small)
                        Button(t("重新下载", "Download again")) { Task { await termPackManager.downloadMeSH() } }.controlSize(.small)
                    } else {
                        Button(t("下载并整理", "Download and build")) { Task { await termPackManager.downloadMeSH() } }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(termPackManager.downloadingPackID != nil)
                    }
                }
                officialRow(
                    icon: "building.columns",
                    title: t("IATE 欧盟术语库（欧盟 24 种语言）", "IATE (EU term base, 24 languages)"),
                    detail: t("先在官网导出 TBX，再导入到这里", "Export a TBX file on the site, then import it"),
                    info: t("欧盟机构共用的术语库，法律、金融、医学等领域都有。在官网用 EU Login 登录，选好领域和语言后导出 TBX 文件（每次最多 5,000 条），再导入到这里。每种语言各生成一份，按领域分文件夹。", "The EU institutions' term base. Sign in with EU Login, export a TBX file for your domains and languages (5,000 entries per export), then import it here: one lexicon per language, in folders by domain."),
                    status: nil
                ) {
                    Button(t("打开下载页", "Open download page")) {
                        if let url = URL(string: "https://iate.europa.eu/download-iate") { NSWorkspace.shared.open(url) }
                    }
                    .controlSize(.small)
                    Button(t("导入 TBX…", "Import TBX…")) { importTBXFile() }
                        .controlSize(.small)
                }
                if let stage = termPackManager.officialStage {
                    Text(stage).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func officialRow<Buttons: View>(icon: String, title: String, detail: String, info: String, status: String?, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(LexiconPalette.slate).frame(width: 18).padding(.top, 4)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: DS.Space.xs) {
                    Text(title).font(.callout.weight(.medium))
                    InfoButton(info)
                }
                HelpText(detail)
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 6)
            HStack(spacing: 8) { buttons() }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func importTBXFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "tbx") ?? .xml, .xml]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let languages = activeSourceLanguages
        Task { await termPackManager.importTBX(url: url, languages: languages) }
    }

    // MARK: - GitHub repository scan

    private var repoScanBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(t("GitHub 仓库地址，例如 github.com/iDvel/rime-ice", "GitHub repository, e.g. github.com/iDvel/rime-ice"), text: Binding(get: { state.repoURL }, set: { state.repoURL = $0 }))
                    .textFieldStyle(.roundedBorder)
                Button(state.repoScanning ? t("查找中…", "Scanning…") : t("找出词典文件", "Find dictionary files")) {
                    let input = state.repoURL
                    state.repoScanning = true
                    state.repoError = nil
                    Task {
                        do {
                            let files = try await GitHubRepoScanner.scan(input)
                            state.repoFiles = files
                            state.repoSelected = []
                            if files.isEmpty { state.repoError = t("这个仓库里没找到词典文件（.txt、.dict.yaml、.csv、.json、.scel、.tbx）。", "No dictionary files found.") }
                        } catch {
                            state.repoError = error.localizedDescription
                        }
                        state.repoScanning = false
                    }
                }
                .controlSize(.small)
                .disabled(state.repoScanning || state.repoURL.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let error = state.repoError {
                Text(error).font(.caption2).foregroundStyle(LexiconPalette.terracotta)
            }
            if !state.repoFiles.isEmpty {
                HStack {
                    Text(t("找到 \(state.repoFiles.count) 个文件，勾选要安装的：", "\(state.repoFiles.count) files; check the ones to install:"))
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button(t("全选", "All")) { state.repoSelected = Set(state.repoFiles.map(\.path)) }.buttonStyle(.link).font(.caption2)
                    Button(t("全不选", "None")) { state.repoSelected = [] }.buttonStyle(.link).font(.caption2)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(state.repoFiles) { file in
                            Toggle(isOn: Binding(
                                get: { state.repoSelected.contains(file.path) },
                                set: { on in if on { state.repoSelected.insert(file.path) } else { state.repoSelected.remove(file.path) } }
                            )) {
                                HStack {
                                    Text(file.path).font(.caption).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file)).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                    .padding(.trailing, 16)
                }
                .frame(maxHeight: 180)
                .macOSScrollGutter()
                Button(t("安装所选 \(state.repoSelected.count) 个", "Install \(state.repoSelected.count) selected")) {
                    let files = state.repoFiles.filter { state.repoSelected.contains($0.path) }
                    let category = state.linkCategory
                    Task {
                        await termPackManager.installRepoFiles(files, category: category, useChinaMirror: settings.useHFMirror)
                        state.repoSelected = []
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(state.repoSelected.isEmpty || termPackManager.downloadingPackID != nil)
            }
        }
    }

    // MARK: - Third-party lists

    private var catalogCard: some View {
        let items = filteredCatalog
        return card(title: t("其他开源词表", "Other open word lists"), info: t("别人整理的现成词表，没有分文件夹，装好后整份参与。许可证见每一行。", "Ready-made lists by others, without folders; the whole list takes part once installed. Licences are on each row.")) {
            VStack(alignment: .leading, spacing: 8) {
                HelpText(t("显示 \(items.count) / \(termPackManager.catalog.filter { !$0.isCurated }.count) 个，同一个词只算一次", "Showing \(items.count) of \(termPackManager.catalog.filter { !$0.isCurated }.count); duplicates count once"))
                if items.isEmpty {
                    emptyNote(t("没有符合筛选的词表。", "No list matches the filters."))
                }
                VStack(spacing: 8) {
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

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: item.category.systemImage)
                    .foregroundStyle(.tint)
                    .frame(width: 18)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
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
                    HStack(spacing: 12) {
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
                VStack(alignment: .trailing, spacing: 4) {
                    if downloading {
                        ProgressView(value: min(1, max(0, termPackManager.downloadProgress)))
                            .frame(width: 90)
                    } else if let installed {
                        HStack(spacing: 8) {
                            if upgradable {
                                Button(t("更新", "Update")) { termPackManager.downloadPack(item, useChinaMirror: settings.useHFMirror) }
                                    .controlSize(.small)
                            }
                            Button(t("查看词条", "Browse")) { openInTree(installed) }
                                .controlSize(.small)
                            sourceMenu(installed)
                        }
                    } else {
                        HStack(spacing: 8) {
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
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("实际共 \(preview.total.formatted()) 个词，前 \(preview.sample.count) 个：", "\(preview.total.formatted()) terms; first \(preview.sample.count):"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(preview.sample.joined(separator: "、"))
                        .font(.caption)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.isFrequencyList {
                        HelpText(t("词频表：只默认勾选最专业的 \(LexiconStore.defaultInstallSelectionCap.formatted()) 个词", "Frequency list: only the top \(LexiconStore.defaultInstallSelectionCap.formatted()) term-like words are checked"))
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func tag(_ text: String, color: Color = .secondary) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 4)
            .padding(.vertical, 0)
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
                    message: t("词库文件（\(pack.termCount.formatted()) 词）会移到废纸篓，它的勾选和钉住也会清掉。可以撤销。", "The file (\(pack.termCount.formatted()) terms) goes to the Trash and its checks and pins are cleared. You can undo."),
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
        .menuIndicator(.hidden)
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
        card(title: t("从 GitHub、链接或文件安装", "Install from GitHub, a link or a file"), info: t("填 GitHub 仓库地址会列出里面所有词典文件（.dict.yaml、.txt、.csv、.json、.scel、.tbx 等），勾选后一起装。也可以填单个文件的链接，或从本机选择文件。", "A GitHub repository lists all its dictionary files (.dict.yaml, .txt, .csv, .json, .scel, .tbx…) to install together. A link to one file or a local file works too.")) {
            VStack(alignment: .leading, spacing: 8) {
                repoScanBlock
                Divider()
                HStack(spacing: 8) {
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
                        .font(.callout.monospaced())
                        .frame(height: 80)
                        .padding(4)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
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
                card(title: t("你自己装的来源", "Sources you added")) {
                    VStack(spacing: 4) {
                        ForEach(extra) { pack in
                            HStack(spacing: 8) {
                                Image(systemName: pack.category.systemImage).foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 4) {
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
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
        }
    }

    private func importSourceFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .commaSeparatedText, .tabSeparatedText, .yaml, .json, UTType(filenameExtension: "scel") ?? .data]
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
