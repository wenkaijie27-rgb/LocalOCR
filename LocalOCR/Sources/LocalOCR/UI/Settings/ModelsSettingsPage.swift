import AppKit
import LocalOCRCore
import SwiftUI

/// The Models page: what each role uses now, then every model by capability and role.
/// Every role is managed the same way (pick, install, update, roll back, delete), whatever its runtime.
struct ModelsSettingsPage: View {
    @Bindable var settings: AppSettings
    let uiState: UIInteractionState
    let installer: ModelInstaller
    let updateChecker: ModelUpdateChecker
    let setupManager: EnvironmentSetupManager
    let noticeCenter: ModelNoticeCenter
    let onSelectionChanged: () -> Void

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    /// A role group shows its filters only past this many models.
    private static let filterThreshold = 8
    private static let pickerWidth: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            if !noticeCenter.notices.isEmpty {
                noticesCard
            }
            inUseCard
            libraryCard
        }
        .task {
            await uiState.catalogDiscovery.refreshIfStale(
                useMirror: settings.useHFMirror,
                installed: uiState.installedModels,
                updateChecker: updateChecker,
                settings: settings
            )
        }
    }

    // MARK: - Fallback notices

    private var noticesCard: some View {
        SettingsCard(t("有模型没能用上", "A model could not be used"), accessory: {
            Button(t("知道了", "Dismiss")) { noticeCenter.clearAll() }
                .controlSize(.small)
        }) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                ForEach(noticeCenter.notices) { notice in
                    StatusLine(notice.localizedText(lang), kind: .warning)
                }
            }
        }
    }

    // MARK: - Models in use

    private var inUseCard: some View {
        SettingsCard(t("正在使用的模型", "Models in use"), info: t(
            "每一项各管一件事，可以分别更换。换上的模型用不了时，会自动改用上一个版本，再不行就用系统自带的。",
            "Each row does one job and can be changed on its own. If a new model fails, the previous version is used, then the one built into macOS."
        ), accessory: {
            modelFoldersMenu
        }) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                ForEach(Array(ModelCapability.allCases.enumerated()), id: \.element) { index, capability in
                    if index > 0 { GroupDivider() }
                    Label(capability.localizedTitle(lang), systemImage: capability.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(capability.roles) { role in
                        roleSelectionRow(role)
                    }
                }
            }
        }
    }

    private func roleSelectionRow(_ role: ModelRole) -> some View {
        SettingsRow(role.localizedTitle(lang), help: usedInLine(role)) {
            if role.isComingSoon {
                TagLabel(t("即将推出", "Coming soon"))
            } else {
                Picker("", selection: selectionBinding(role)) {
                    ForEach(pickerChoices(for: role), id: \.id) { choice in
                        Text(choice.label).tag(choice.id)
                    }
                }
                .labelsHidden()
                .frame(width: Self.pickerWidth, alignment: .trailing)
            }
        }
    }

    private func usedInLine(_ role: ModelRole) -> String {
        t("用在：", "Used in: ") + role.localizedUsedIn(lang)
    }

    private func selectionBinding(_ role: ModelRole) -> Binding<String> {
        Binding(
            get: { settings.selectedModelID(for: role) },
            set: { newID in
                settings.switchModel(newID, for: role)
                noticeCenter.clear(role: role)
                onSelectionChanged()
            }
        )
    }

    /// System model first, then installed ones (kept previous versions last), the current id if it is
    /// not on disk, and "off" for optional roles.
    private func pickerChoices(for role: ModelRole) -> [(id: String, label: String)] {
        var rows: [(id: String, label: String)] = []
        var seen = Set<String>()
        func add(_ id: String, _ label: String) {
            let key = id.lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            rows.append((id, label))
        }
        if let system = ModelCatalog.systemEntry(for: role) {
            add(system.id, system.localizedName(lang))
        }
        let installed = uiState.installedModels.models(for: role)
        for model in installed where model.location != .previousVersion {
            add(model.id, displayName(for: model))
        }
        for model in installed where model.location == .previousVersion {
            add(model.id, t("上一个版本：", "Previous: ") + model.displayName)
        }
        let current = settings.selectedModelID(for: role)
        if !current.isEmpty {
            let name = ModelCatalog.entry(id: current)?.localizedName(lang) ?? URL(fileURLWithPath: current).lastPathComponent
            add(current, name + t("（未安装）", " (not installed)"))
        }
        if role.isOptional {
            add("", role.localizedOffTitle(lang))
        }
        return rows
    }

    private func displayName(for model: DiscoveredModel) -> String {
        let name = ModelCatalog.entry(id: model.id)?.localizedName(lang) ?? model.displayName
        return model.sizeMB > 0 ? "\(name)（\(Self.sizeText(model.sizeMB))）" : name
    }

    private var modelFoldersMenu: some View {
        Menu {
            Button(t("下载的模型", "Downloaded models")) { openFolder(settings.hubModelsDirectoryURL) }
            Button(t("自己放的模型", "My own models")) { openFolder(settings.customModelsDirectoryURL) }
            Button(t("语音模型", "Speech models")) { openFolder(settings.whisperModelsDirectoryURL) }
            Divider()
            Button(t("模型总文件夹", "All models")) { openFolder(settings.modelsDirectoryURL) }
        } label: {
            Label(t("模型文件夹", "Model folders"), systemImage: "folder")
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .fixedSize()
    }

    // MARK: - All models

    private var activeCapability: ModelCapability { uiState.selectedModelCapability }

    private var libraryCard: some View {
        SettingsCard(t("全部模型", "All models"), accessory: {
            HStack(spacing: DS.Space.m) {
                Toggle(t("用国内镜像下载", "Download via China mirror"), isOn: $settings.useHFMirror)
                    .font(.caption)
                Button {
                    refreshLibrary()
                } label: {
                    Label(
                        uiState.catalogDiscovery.isRefreshing ? t("同步中…", "Syncing…") : t("刷新列表", "Refresh"),
                        systemImage: "arrow.clockwise"
                    )
                }
                .controlSize(.small)
                .disabled(uiState.catalogDiscovery.isRefreshing)
            }
        }) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                storageReadout
                listFreshnessLine
                capabilityTabs
                capabilityActions
                ForEach(activeCapability.roles) { role in
                    GroupDivider()
                    roleGroup(role)
                }
                GroupDivider()
                addModelField
                progressFooter
                if let line = uiState.modelUninstallMessage ?? updateChecker.lastCheckMessage {
                    HelpText(line)
                }
            }
        }
    }

    private var capabilityTabs: some View {
        WrappingFlowLayout(horizontalSpacing: DS.Space.s, verticalSpacing: DS.Space.s) {
            ForEach(ModelCapability.allCases) { capability in
                let selected = capability == activeCapability
                let count = capabilityCount(capability)
                Button {
                    uiState.selectedModelCapability = capability
                } label: {
                    HStack(spacing: DS.Space.s) {
                        Image(systemName: selected ? "checkmark" : capability.systemImage)
                        Text(capability.localizedTitle(lang))
                            .lineLimit(1)
                            .fixedSize()
                        Text(t("已装 \(count.installed) · 可用 \(count.usable)", "\(count.installed) installed · \(count.usable) available"))
                            .font(.caption2.monospacedDigit())
                            .opacity(0.75)
                        if !updateChecker.upgrades(for: capability).isEmpty {
                            Circle().fill(Color.red).frame(width: 6, height: 6)
                                .accessibilityLabel(Text(t("有更新", "Updates available")))
                        }
                    }
                    .font(.callout)
                    .padding(.horizontal, DS.Space.m)
                    .padding(.vertical, DS.Space.xs)
                    .frame(minHeight: 24)
                    .contentShape(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
                }
                .buttonStyle(OptionButtonStyle(selected: selected))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(t("模型类别", "Model kind")))
    }

    private var storageReadout: some View {
        let installed = uiState.installedModels.all
        let current = installed.filter { $0.location != .previousVersion }
        let previous = installed.filter { $0.location == .previousVersion }
        let totalMB = installed.reduce(0) { $0 + $1.sizeMB }
        return ReadoutPanel {
            ReadoutRow(t("模型文件夹", "Model folder"), value: settings.modelsDirectoryURL.path, monospaced: true, selectable: true)
            ReadoutRow(t("已占用", "Disk use"), value: previous.isEmpty
                ? t("\(Self.sizeText(totalMB)) · \(current.count) 个模型", "\(Self.sizeText(totalMB)) · \(current.count) models")
                : t("\(Self.sizeText(totalMB)) · \(current.count) 个模型，\(previous.count) 个旧版本", "\(Self.sizeText(totalMB)) · \(current.count) models, \(previous.count) previous versions"))
        }
    }

    private var capabilityActions: some View {
        let upgrades = updateChecker.upgrades(for: activeCapability)
        return HStack(spacing: DS.Space.s) {
            HelpText(t(
                "按这台 \(uiState.hardwareProfile.memoryGB) GB 内存的 Mac 排序",
                "Sorted for this \(uiState.hardwareProfile.memoryGB) GB Mac"
            ))
            Spacer(minLength: DS.Space.s)
            if !upgrades.isEmpty {
                Button(t("全部更新（\(upgrades.count)）", "Update all (\(upgrades.count))")) {
                    installUpgrades(upgrades)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isBusy)
            }
            Button(updateChecker.isChecking && updateChecker.checkingRole == nil ? t("检查中…", "Checking…") : t("检查这一类的更新", "Check this kind")) {
                checkUpdates(roles: activeCapability.roles)
            }
            .controlSize(.small)
            .disabled(updateChecker.isChecking)
        }
    }

    /// Real counts for a tab: models on disk, and families the app can run (the built-in model counts as one).
    private func capabilityCount(_ capability: ModelCapability) -> (installed: Int, usable: Int) {
        var installed = 0
        var usable = 0
        for role in capability.roles where !role.isComingSoon {
            let listing = listing(for: role, criteria: ModelFilterCriteria())
            installed += listing.installedCount
            usable += listing.usableCount
        }
        return (installed, usable)
    }

    /// When the online list was last read, and a warning when part of it could not be read.
    @ViewBuilder
    private var listFreshnessLine: some View {
        let discovery = uiState.catalogDiscovery
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            if discovery.isRefreshing {
                HelpText(t("正在从 Hugging Face 读取最新的模型列表…", "Reading the latest model list from Hugging Face…"))
            } else if let date = discovery.lastRefreshedAt {
                HelpText(t(
                    "列表更新于 \(Self.dateText(date))，打开这一页时每天自动更新一次；没有网络时用上次的结果。",
                    "List updated \(Self.dateText(date)); it refreshes once a day when this page opens and works offline from the last result."
                ))
            } else {
                HelpText(t("还没从 Hugging Face 读过模型列表，现在只显示内置的推荐模型。", "The online list has not been read yet; only the built-in picks are shown."))
            }
            if !discovery.incompleteRoles.isEmpty {
                let names = discovery.incompleteRoles.sorted { $0.rawValue < $1.rawValue }.map { $0.localizedTitle(lang) }.joined(separator: "、")
                StatusLine(t(
                    "这几类没读全，列表可能不完整：\(names)",
                    "May be incomplete: \(names)"
                ), kind: .warning)
            } else if let error = discovery.lastError {
                StatusLine(t("列表可能不完整：", "The list may be incomplete: ") + error, kind: .warning)
            }
        }
    }

    static func dateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }

    // MARK: Role group

    /// A role's models grouped into families: the ones the app can run, and the ones it cannot (yet).
    private struct RoleListing {
        var families: [ModelFamilyGroup]
        var unsupported: [ModelFamilyGroup]
        var installedCount: Int
        var usableCount: Int
        var totalEntries: Int
    }

    private func listing(for role: ModelRole, criteria: ModelFilterCriteria) -> RoleListing {
        let items = allItems(for: role, criteria: criteria).map { ModelTrialRecord.applied(to: $0, installed: isInstalled($0)) }
        let order = Dictionary(items.enumerated().map { ($0.element.id.lowercased(), $0.offset) }, uniquingKeysWith: { a, _ in a })
        let groups = ModelFamilyGroup.group(items) { lhs, rhs in
            let li = isInstalled(lhs), ri = isInstalled(rhs)
            if li != ri { return li }
            return (order[lhs.id.lowercased()] ?? .max) < (order[rhs.id.lowercased()] ?? .max)
        }
        // Installed first, then models made for the task, then general models that can also do it.
        let usableAll = groups.filter { $0.isUsable || $0.variants.contains(where: isInstalled) }
        let installedFirst = usableAll.filter { $0.variants.contains(where: isInstalled) }
        let rest = usableAll.filter { !$0.variants.contains(where: isInstalled) }
        let usable = installedFirst + rest.filter { !$0.representative.generalPurpose } + rest.filter(\.representative.generalPurpose)
        let other = groups.filter { !($0.isUsable || $0.variants.contains(where: isInstalled)) }
        let system = ModelCatalog.systemEntry(for: role) != nil ? 1 : 0
        return RoleListing(
            families: usable,
            unsupported: other,
            installedCount: items.filter { isInstalled($0) }.count + system,
            usableCount: usable.count + system,
            totalEntries: items.count
        )
    }

    /// The variant a family row shows: the one picked from its menu, else the installed one, else the best.
    private func shownVariant(_ family: ModelFamilyGroup) -> ModelEntry {
        if let picked = uiState.modelVariantChoice[family.key],
           let entry = family.variants.first(where: { $0.id.lowercased() == picked.lowercased() }) {
            return entry
        }
        if let active = family.variants.first(where: { isActive($0.id, role: $0.role) }) { return active }
        return family.variants.first(where: isInstalled) ?? family.representative
    }

    /// Families shown before "显示全部".
    private static let firstFamilies = 15

    private func roleGroup(_ role: ModelRole) -> some View {
        let full = listing(for: role, criteria: ModelFilterCriteria())
        let showsFilters = full.totalEntries > Self.filterThreshold
        let criteria = uiState.filter(for: role)
        let shown = showsFilters && criteria.isActive ? listing(for: role, criteria: criteria) : full
        let system = ModelCatalog.systemEntry(for: role)
        let kept = uiState.installedModels.models(for: role).filter { $0.location == .previousVersion }
        let roleUpgrades = updateChecker.upgrades(for: role)
        let showAll = uiState.modelShowAll.contains(role) || criteria.isActive
        let families = showAll ? shown.families : Array(shown.families.prefix(Self.firstFamilies))

        return VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Text(role.localizedTitle(lang)).font(.subheadline.weight(.semibold))
                if !role.isComingSoon {
                    TagLabel(t("已装 \(full.installedCount) · 可用 \(full.usableCount)", "\(full.installedCount) installed · \(full.usableCount) available"))
                }
                if role.isOptional && !role.isComingSoon {
                    TagLabel(t("可以不用", "Optional"))
                }
                Spacer(minLength: DS.Space.s)
                if role.isComingSoon {
                    TagLabel(t("即将推出", "Coming soon"))
                } else {
                    if !roleUpgrades.isEmpty {
                        Button(t("更新（\(roleUpgrades.count)）", "Update (\(roleUpgrades.count))")) {
                            installUpgrades(roleUpgrades)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                        .disabled(isBusy)
                    }
                    Button(updateChecker.checkingRole == role ? t("检查中…", "Checking…") : t("检查更新", "Check for updates")) {
                        checkUpdates(roles: [role])
                    }
                    .controlSize(.small)
                    .disabled(updateChecker.isChecking)
                }
            }
            HelpText(usedInLine(role))

            if role.isComingSoon {
                HelpText(t("还没有能用的模型，之后会加进来", "No model yet; it will be added later"))
            } else {
                if showsFilters {
                    filterBar(role, items: allItems(for: role, criteria: ModelFilterCriteria()))
                }
                searchResultsSection(role)
                VStack(alignment: .leading, spacing: 0) {
                    let rows = rowsFor(system: system, families: families, kept: kept)
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider() }
                        switch row {
                        case .entry(let entry): entryRow(entry, family: nil)
                        case .family(let family): entryRow(shownVariant(family), family: family)
                        case .kept(let model): keptRow(model)
                        case .heading(let text): HelpText(text).padding(.vertical, DS.Space.xs)
                        }
                    }
                    if rows.isEmpty {
                        HelpText(t("没有符合筛选的模型", "No models match the filters"))
                            .padding(.vertical, DS.Space.s)
                    }
                }
                if !showAll && shown.families.count > Self.firstFamilies {
                    Button(t("显示全部 \(shown.families.count) 个", "Show all \(shown.families.count)")) {
                        uiState.modelShowAll.insert(role)
                    }
                    .controlSize(.small)
                } else if uiState.modelShowAll.contains(role) && !criteria.isActive && shown.families.count > Self.firstFamilies {
                    Button(t("收起", "Show fewer")) { uiState.modelShowAll.remove(role) }
                        .controlSize(.small)
                }
                if !shown.unsupported.isEmpty {
                    unsupportedSection(role, families: shown.unsupported)
                }
            }
        }
    }

    private enum GroupRow: Identifiable {
        case entry(ModelEntry)
        case family(ModelFamilyGroup)
        case kept(DiscoveredModel)
        case heading(String)
        var id: String {
            switch self {
            case .heading(let text): "h:" + text
            case .entry(let e): "e:" + e.id
            case .family(let f): "f:" + f.key
            case .kept(let m): "k:" + m.id
            }
        }
    }

    private func rowsFor(system: ModelEntry?, families: [ModelFamilyGroup], kept: [DiscoveredModel]) -> [GroupRow] {
        var rows: [GroupRow] = []
        if let system { rows.append(.entry(system)) }
        for (index, family) in families.enumerated() {
            let general = family.representative.generalPurpose && !family.variants.contains(where: isInstalled)
            let previousGeneral = index > 0 && families[index - 1].representative.generalPurpose && !families[index - 1].variants.contains(where: isInstalled)
            if general && !previousGeneral && index > 0 {
                rows.append(.heading(t("下面是通用看图模型：也能识别文字，但不是专门为此训练的。", "General vision models below: they can read text, but were not trained for it.")))
            }
            rows.append(.family(family))
        }
        rows += kept.map { .kept($0) }
        return rows
    }

    private func allItems(for role: ModelRole, criteria: ModelFilterCriteria) -> [ModelEntry] {
        guard !role.isComingSoon else { return [] }
        return ModelCatalog.mergedAndSortedItems(
            for: role,
            hardware: uiState.hardwareProfile,
            installedModels: uiState.installedModels,
            liveItems: uiState.catalogDiscovery.liveItems,
            upgrades: updateChecker.availableUpgrades,
            criteria: criteria
        )
    }

    // MARK: Not supported yet

    private func unsupportedSection(_ role: ModelRole, families: [ModelFamilyGroup]) -> some View {
        let open = uiState.modelUnsupportedExpanded.contains(role)
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button {
                if open { uiState.modelUnsupportedExpanded.remove(role) } else { uiState.modelUnsupportedExpanded.insert(role) }
            } label: {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                    Text(t("暂不支持 · \(families.count) 个", "Not supported yet · \(families.count)"))
                        .font(.caption.weight(.semibold))
                    Text(t("Hugging Face 上也有，但 App 现在还运行不了，每个都写了原因", "Also on Hugging Face, but the app cannot run them yet; each says why"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(open ? [.isSelected] : [])
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(families.enumerated()), id: \.element.id) { index, family in
                        if index > 0 { Divider() }
                        unsupportedRow(family)
                    }
                }
                .padding(.leading, DS.Space.m)
            }
        }
        .padding(.top, DS.Space.xs)
    }

    private func unsupportedRow(_ family: ModelFamilyGroup) -> some View {
        let entry = family.representative
        return HStack(alignment: .center, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.s) {
                    Text(entry.localizedName(lang))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    TagLabel(entry.support.localizedTitle(lang), color: entry.support == .gated ? .orange : .secondary)
                    if family.variants.count > 1 {
                        TagLabel(t("\(family.variants.count) 个版本", "\(family.variants.count) versions"))
                    }
                    if let dl = family.variants.compactMap(\.downloadsCount).max(), dl > 0 {
                        Text("↓ \(Self.formatCount(dl))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if let reason = entry.support.localizedReason(lang) {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(entry.sourceRepoID)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: DS.Space.s)
            Button(t("打开页面", "Open Page")) { openModelPage(entry) }
                .controlSize(.small)
        }
        .padding(.vertical, DS.Space.s)
    }

    private func openModelPage(_ entry: ModelEntry) {
        let host = settings.useHFMirror ? "https://hf-mirror.com" : "https://huggingface.co"
        if let url = URL(string: "\(host)/\(entry.sourceRepoID)") { NSWorkspace.shared.open(url) }
    }

    // MARK: Live search

    @ViewBuilder
    private func searchResultsSection(_ role: ModelRole) -> some View {
        let discovery = uiState.catalogDiscovery
        if discovery.searchingRole == role {
            HStack(spacing: DS.Space.s) {
                ProgressView().controlSize(.small)
                HelpText(t("正在 Hugging Face 上搜…", "Searching Hugging Face…"))
            }
        } else if let results = discovery.searchResults[role] {
            let groups = ModelFamilyGroup.group(results) { ($0.downloadsCount ?? 0) > ($1.downloadsCount ?? 0) }
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack {
                    Text(t("Hugging Face 上的搜索结果 · \(groups.count) 个", "Results on Hugging Face · \(groups.count)"))
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button(t("关闭", "Close")) { discovery.clearSearch(role: role) }
                        .controlSize(.small)
                }
                if groups.isEmpty {
                    HelpText(t("没有搜到这一类的模型", "Nothing of this kind was found"))
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(groups.prefix(30).enumerated()), id: \.element.id) { index, family in
                        if index > 0 { Divider() }
                        if family.isUsable {
                            entryRow(shownVariant(family), family: family)
                        } else {
                            unsupportedRow(family)
                        }
                    }
                }
            }
            .padding(DS.Space.s)
            .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
        }
    }

    private func isInstalled(_ entry: ModelEntry) -> Bool {
        entry.isSystem || uiState.installedModels.contains(id: entry.id)
    }

    private func isActive(_ id: String, role: ModelRole) -> Bool {
        settings.selectedModelID(for: role).lowercased() == id.lowercased()
    }

    // MARK: Rows

    /// For speech models: whether the term list reaches the model and where word times come from.
    private func speechNote(_ entry: ModelEntry) -> String? {
        guard entry.role == .transcribe, !entry.isSystem else { return nil }
        if SpeechModelKind.isAligner(entry.id) {
            return t("对齐模型：不单独转写。装上后，只出文字的语音模型会用它补逐词时间，区分说话人更准。",
                     "Aligner: does not transcribe. Once installed, speech models that give only text use it for word times, so speaker labels are more precise.")
        }
        let alignerInstalled = uiState.installedModels.models(for: .transcribe).contains { SpeechModelKind.isAligner($0.id) }
        switch entry.runtime {
        case .whisperCpp:
            return SpeechModelFeatures.whisperCpp.note(alignerInstalled: alignerInstalled, lang)
        case .mlx:
            let arch = uiState.catalogDiscovery.architectures
            let module = entry.speechModule ?? arch?.audioModule(modelType: nil, name: entry.id)
            return SpeechModelFeatures.mlx(module: module, architectures: arch)?.note(alignerInstalled: alignerInstalled, lang)
        default:
            return nil
        }
    }

    private func entryRow(_ entry: ModelEntry, family: ModelFamilyGroup?) -> some View {
        let installed = isInstalled(entry)
        let discovered = entry.isSystem ? nil : uiState.installedModels.model(id: entry.id)
        let active = isActive(entry.id, role: entry.role)
        let compat = ModelCatalog.compatibility(for: entry, hardware: uiState.hardwareProfile)
        let blocked = !compat.isInstallable && !installed
        let upgrade = installed ? updateChecker.upgrades(for: entry.role).first { $0.installedID.lowercased() == entry.id.lowercased() } : nil

        return HStack(alignment: .center, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.s) {
                    Text(entry.localizedName(lang))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(blocked ? .secondary : .primary)
                        .lineLimit(1)
                    if let family {
                        variantMenu(family, shown: entry)
                    }
                    if let dl = entry.downloadsCount, dl > 0 {
                        Text("↓ \(Self.formatCount(dl))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                WrappingFlowLayout(horizontalSpacing: DS.Space.xs, verticalSpacing: DS.Space.xs) {
                    TagLabel(entry.runtime.tagTitle(lang), color: entry.isSystem ? .green : .secondary)
                    if !entry.isSystem && !entry.sizeDescription.isEmpty {
                        TagLabel(entry.parameterLabel.isEmpty ? entry.sizeDescription : "\(entry.parameterLabel) · \(entry.sizeDescription)")
                    }
                    if compat == .recommended && !entry.isSystem && entry.licenseNotice == nil {
                        TagLabel(t("本机推荐", "Recommended"), color: .accentColor)
                    }
                    if let notice = entry.localizedLicenseNotice(lang) {
                        TagLabel(t("需自行下载 · \(notice)", "Download yourself · \(notice)"), color: .orange)
                    }
                    if installed && !entry.isSystem {
                        TagLabel(t("本机试运行通过", "Ran on this Mac"), color: .green)
                    } else if entry.isLiveDiscovered && entry.support.isInstallable {
                        // Found online and judged from its files; it is run for real when downloaded.
                        TagLabel(t("在线找到 · 按文件判断", "Found online · judged by its files"), color: .cyan)
                    } else if entry.isLiveDiscovered {
                        TagLabel(t("在线找到", "Found online"), color: .cyan)
                    }
                }
                Text(entry.localizedDescription(lang))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = speechNote(entry) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let attribution = entry.attribution {
                    Text(t("模型来源：", "Model: ") + attribution)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let reason = compat.localizedReason(lang), !installed {
                    Text(reason).font(.caption2).foregroundStyle(.orange)
                } else if !entry.isSystem {
                    Text(entry.id)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: DS.Space.s)

            HStack(spacing: DS.Space.s) {
                if let upgrade {
                    Button(t("更新", "Update")) { installUpgrades([upgrade]) }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                        .disabled(isBusy)
                        .help(upgrade.localizedSummary(lang))
                }
                if entry.id == ModelCatalog.appleTranslationID {
                    Button(t("系统设置…", "System Settings…")) { openTranslationSettings() }
                        .controlSize(.small)
                }
                if installed {
                    if SpeechModelKind.isAligner(entry.id) {
                        TagLabel(t("辅助模型", "Helper"), color: .secondary)
                    } else if active {
                        TagLabel(t("正在使用", "In use"), color: .green)
                    } else {
                        Button(t("使用", "Use")) { use(entry.id, role: entry.role) }
                            .controlSize(.small)
                    }
                    if let discovered {
                        fileButtons(discovered, displayName: entry.localizedName(lang))
                    }
                } else if !entry.support.isInstallable {
                    TagLabel(entry.support.localizedTitle(lang), color: .secondary)
                } else if blocked {
                    TagLabel(t("内存不够", "Not enough memory"), color: .orange)
                } else if installer.activeID == entry.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button(t("下载", "Download")) { download(entry) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isBusy)
                }
            }
        }
        .padding(.vertical, DS.Space.s)
        .opacity(blocked ? 0.6 : 1)
    }

    /// The other packings of the same model (sizes, quantizations, re-uploads).
    @ViewBuilder
    private func variantMenu(_ family: ModelFamilyGroup, shown: ModelEntry) -> some View {
        let usable = family.variants.filter { $0.support.isInstallable || isInstalled($0) }
        let others = family.variants.count - usable.count
        if usable.count > 1 {
            Menu {
                ForEach(usable, id: \.id) { variant in
                    Button {
                        uiState.modelVariantChoice[family.key] = variant.id
                    } label: {
                        Text((variant.id == shown.id ? "✓ " : "") + variant.variantLabel(lang) + (isInstalled(variant) ? t("（已装）", " (installed)") : ""))
                    }
                }
                if others > 0 {
                    Divider()
                    Text(t("另有 \(others) 个格式 App 用不了", "\(others) more in formats the app cannot run"))
                }
            } label: {
                Text(t("\(usable.count) 个版本", "\(usable.count) versions"))
                    .font(.caption2)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(t("同一个模型的不同大小、压缩方式或上传者", "The same model in other sizes, packings or uploads"))
        }
    }

    private func keptRow(_ model: DiscoveredModel) -> some View {
        let active = isActive(model.id, role: model.role)
        return HStack(spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.s) {
                    Text(model.displayName).font(.callout.weight(.medium)).lineLimit(1)
                    TagLabel(model.runtime.tagTitle(lang))
                    TagLabel(t("上一个版本", "Previous version"), color: .orange)
                    if model.sizeMB > 0 { TagLabel(Self.sizeText(model.sizeMB)) }
                }
                HelpText(t("更新后留下的旧版本，新版本用不了时会自动改用它", "Kept after an update; used if the new version fails"))
            }
            Spacer(minLength: DS.Space.s)
            HStack(spacing: DS.Space.s) {
                if active {
                    TagLabel(t("正在使用", "In use"), color: .green)
                } else {
                    Button(t("改回这个版本", "Use this version")) { use(model.id, role: model.role) }
                        .controlSize(.small)
                }
                fileButtons(model, displayName: model.displayName)
            }
        }
        .padding(.vertical, DS.Space.s)
    }

    @ViewBuilder
    private func fileButtons(_ model: DiscoveredModel, displayName: String) -> some View {
        if let target = ModelStorageManager.resolveTarget(for: model, ocrBasePath: settings.ocrBasePath, transcribeBasePath: settings.transcribeBasePath) {
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([target.revealURL])
            } label: {
                Image(systemName: "folder")
            }
            .controlSize(.small)
            .help(t("在访达中显示", "Show in Finder"))

            Button(role: .destructive) {
                confirmAndUninstall(model, displayName: displayName)
            } label: {
                Image(systemName: "trash")
            }
            .controlSize(.small)
            .help(t("删除这个模型", "Delete this model"))
        }
    }

    // MARK: Filters (only for big groups)

    private func filterBar(_ role: ModelRole, items: [ModelEntry]) -> some View {
        let criteria = uiState.filter(for: role)
        let vendors = Set(items.map(\.vendor))
        func binding<V>(_ keyPath: WritableKeyPath<ModelFilterCriteria, V>) -> Binding<V> {
            Binding(
                get: { uiState.filter(for: role)[keyPath: keyPath] },
                set: { value in
                    var next = uiState.filter(for: role)
                    next[keyPath: keyPath] = value
                    uiState.modelFilters[role] = next
                }
            )
        }
        return HStack(spacing: DS.Space.s) {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
                TextField(t("搜索名称或仓库", "Search name or repo"), text: binding(\.searchText))
                    .textFieldStyle(.plain)
                    .font(.caption)
            }
            .padding(.horizontal, DS.Space.s)
            .padding(.vertical, DS.Space.xs)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))

            Picker("", selection: binding(\.vendor)) {
                ForEach(ModelVendor.allCases.filter { $0 == .all || vendors.contains($0) }) { v in
                    Text(v.localizedTitle(lang)).tag(v)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()

            Picker("", selection: binding(\.source)) {
                ForEach(ModelSourceFilter.allCases) { s in
                    Text(s.localizedTitle(lang)).tag(s)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()

            Picker("", selection: binding(\.diskBucket)) {
                ForEach(ModelDiskBucket.allCases) { d in
                    Text(d.localizedTitle(lang)).tag(d)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()

            if criteria.isActive {
                Button(t("清除", "Clear")) { uiState.modelFilters[role] = nil }
                    .controlSize(.small)
            }
            if criteria.searchText.trimmingCharacters(in: .whitespaces).count >= 2 {
                Button(t("在 Hugging Face 上搜", "Search Hugging Face")) {
                    let text = criteria.searchText
                    Task { await uiState.catalogDiscovery.search(text, role: role, useMirror: settings.useHFMirror) }
                }
                .controlSize(.small)
                .disabled(uiState.catalogDiscovery.searchingRole != nil)
            }
        }
    }

    // MARK: Repo field & progress

    private var addModelField: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(t("添加模型", "Add a model")).font(.subheadline.weight(.semibold))
            HStack(spacing: DS.Space.s) {
                TextField(t("Hugging Face 仓库名或链接，或本机的模型文件 / 文件夹路径", "Hugging Face repo or link, or a model file / folder on this Mac"), text: Binding(
                    get: { uiState.customRepoInput },
                    set: {
                        uiState.customRepoInput = $0
                        uiState.modelAddCandidate = nil
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .onSubmit { checkAddInput() }
                Button(t("选择文件…", "Choose…")) { chooseLocalModel() }
                    .disabled(isBusy)
                Button(uiState.modelAddChecking ? t("检查中…", "Checking…") : t("检查", "Check")) { checkAddInput() }
                    .disabled(isBusy || uiState.modelAddChecking || uiState.customRepoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let candidate = uiState.modelAddCandidate {
                HStack(spacing: DS.Space.s) {
                    StatusLine(candidate.message, kind: candidate.entry != nil && candidate.support.isInstallable ? .success : .warning)
                    Spacer(minLength: DS.Space.s)
                    if let entry = candidate.entry, candidate.support.isInstallable {
                        Button(candidate.localURL != nil ? t("导入并试运行", "Import and test") : t("下载并试运行", "Download and test")) {
                            addCandidate(candidate, entry: entry)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isBusy)
                    }
                }
            } else {
                HelpText(t(
                    "自动判断类别和能否运行；试运行不通过就保留原模型",
                    "Kind and support are checked; a failed test run keeps the current model"
                ))
            }
        }
    }

    private func checkAddInput() {
        let text = uiState.customRepoInput
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        uiState.modelAddChecking = true
        Task {
            let candidate = await uiState.catalogDiscovery.resolve(text, useMirror: settings.useHFMirror, lang: lang)
            uiState.modelAddCandidate = candidate
            uiState.modelAddChecking = false
        }
    }

    private func chooseLocalModel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.message = t("选择模型文件（.onnx、.bin、.mlpackage）或模型文件夹", "Choose a model file (.onnx, .bin, .mlpackage) or a model folder")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        uiState.customRepoInput = url.path
        uiState.modelAddCandidate = nil
        checkAddInput()
    }

    private func addCandidate(_ candidate: ModelCandidate, entry: ModelEntry) {
        if let source = candidate.localURL {
            installer.startLocal(source, entry: entry, settings: settings) { _ in
                refreshInstalled()
                onSelectionChanged()
            }
        } else {
            download(entry)
        }
        uiState.modelAddCandidate = nil
    }

    @ViewBuilder
    private var progressFooter: some View {
        if installer.isWorking || !installer.statusMessage.isEmpty {
            progressBlock(
                message: installer.statusMessage,
                progress: installer.progress,
                failed: installer.lastError != nil,
                cancel: installer.isWorking ? { installer.cancel() } : nil
            )
        }
        if setupManager.isConfiguringSubtitle || !setupManager.subtitleStatusMessage.isEmpty {
            progressBlock(
                message: setupManager.subtitleStatusMessage,
                progress: setupManager.subtitleProgress,
                failed: setupManager.subtitleError != nil,
                cancel: nil
            )
        }
    }

    private func progressBlock(message: String, progress: Double?, failed: Bool, cancel: (() -> Void)?) -> some View {
        let clamped = min(1, max(0, progress ?? 0))
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            if progress != nil {
                ProgressView(value: clamped, total: 1)
                    .tint(clamped >= 0.999 ? .green : .accentColor)
            }
            HStack(spacing: DS.Space.s) {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(failed ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DS.Space.s)
                if progress != nil {
                    Text("\(Int((clamped * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let cancel {
                    Button(t("取消", "Cancel"), action: cancel).controlSize(.mini)
                }
            }
        }
    }

    // MARK: - Actions

    private var isBusy: Bool { installer.isWorking || setupManager.isConfiguringSubtitle }

    private func use(_ id: String, role: ModelRole) {
        settings.switchModel(id, for: role)
        noticeCenter.clear(role: role)
        onSelectionChanged()
    }

    private func download(_ entry: ModelEntry) {
        if let notice = entry.localizedLicenseNotice(lang), !confirmLicense(entry, notice: notice) { return }
        if entry.role == .transcribe && !uiState.envStatusWhisperOK {
            // No transcription engine yet: the setup step installs it together with the model.
            setupManager.setupSubtitleEngineAndModel(
                transcribeBasePath: settings.transcribeBasePath,
                useMirror: settings.useHFMirror,
                ocrBasePath: settings.ocrBasePath,
                whisperItem: entry
            ) { _ in
                settings.adoptDefaultTranscribeModelIfUnchosen()
                refreshInstalled()
                uiState.refreshEnvironmentStatus(ocrBasePath: settings.ocrBasePath, transcribeBasePath: settings.transcribeBasePath)
            }
            return
        }
        installer.start([entry], settings: settings) { _ in
            refreshInstalled()
            onSelectionChanged()
        }
    }

    /// Models whose license limits use (AGPL, unclear) are only downloaded after the user has read why.
    private func confirmLicense(_ entry: ModelEntry, notice: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = t("下载「\(entry.localizedName(lang))」？", "Download \"\(entry.localizedName(lang))\"?")
        alert.informativeText = t(
            "这个模型的许可证：\(notice)。App 不会默认使用它，下载前请先在模型页面看清许可证，确认你的用途符合要求。",
            "This model's license: \(notice). The app never uses it by default; check the license on the model page and make sure your use is allowed before downloading."
        )
        alert.addButton(withTitle: t("下载", "Download"))
        alert.addButton(withTitle: t("打开模型页面", "Open Model Page"))
        alert.addButton(withTitle: t("取消", "Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return true
        case .alertSecondButtonReturn:
            if let url = URL(string: "https://huggingface.co/\(entry.id)") { NSWorkspace.shared.open(url) }
            return false
        default:
            return false
        }
    }

    private func installUpgrades(_ upgrades: [ModelUpgradeSuggestion]) {
        var entries: [ModelEntry] = []
        var byID: [String: ModelUpgradeSuggestion] = [:]
        for upgrade in upgrades {
            let entry = ModelCatalog.entry(id: upgrade.candidateID)
                ?? uiState.catalogDiscovery.liveItems.first { $0.id.lowercased() == upgrade.candidateID.lowercased() }
                ?? ModelCatalog.inferEntry(fromRepoID: upgrade.candidateID, role: upgrade.role, isLiveDiscovered: true)
            guard byID[entry.id] == nil else { continue }
            entries.append(entry)
            byID[entry.id] = upgrade
        }
        installer.start(entries, settings: settings, activation: .always, upgrades: byID) { _ in
            refreshInstalled()
            for upgrade in upgrades where uiState.installedModels.contains(id: upgrade.candidateID) {
                updateChecker.resolve(upgrade)
            }
            onSelectionChanged()
        }
    }

    private func checkUpdates(roles: [ModelRole]) {
        refreshInstalled()
        Task {
            for role in roles where !role.isComingSoon {
                await updateChecker.checkForUpdates(installed: uiState.installedModels, settings: settings, role: role, force: true)
            }
        }
    }

    private func refreshLibrary() {
        refreshInstalled()
        Task {
            await uiState.catalogDiscovery.refreshLiveCatalog(
                useMirror: settings.useHFMirror,
                installed: uiState.installedModels,
                updateChecker: updateChecker,
                settings: settings
            )
        }
    }

    private func refreshInstalled() {
        uiState.refreshAllModels(ocrBasePath: settings.ocrBasePath, transcribeBasePath: settings.transcribeBasePath)
    }

    private func openFolder(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    private func openTranslationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func confirmAndUninstall(_ model: DiscoveredModel, displayName: String) {
        guard let target = ModelStorageManager.resolveTarget(for: model, ocrBasePath: settings.ocrBasePath, transcribeBasePath: settings.transcribeBasePath) else {
            uiState.modelUninstallMessage = t("找不到这个模型的文件：\(model.id)", "Model files not found: \(model.id)")
            return
        }
        let active = isActive(model.id, role: model.role)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = t("删除模型「\(displayName)」？", "Delete model \"\(displayName)\"?")
        let activeNote = active
            ? t("\n\n这个模型正在使用，删除后会改用上一个版本或系统自带的。", "\n\nThis model is in use; the previous version or the built-in one will be used instead.")
            : ""
        alert.informativeText = t(
            "大小：约 \(target.formattedSize)\n位置：\(target.deleteRootURL.path)\(activeNote)",
            "Size: ~\(target.formattedSize)\nLocation: \(target.deleteRootURL.path)\(activeNote)"
        )
        let deleteButton = alert.addButton(withTitle: t("永久删除", "Delete Permanently"))
        deleteButton.hasDestructiveAction = true
        alert.addButton(withTitle: t("移到废纸篓", "Move to Trash"))
        alert.addButton(withTitle: t("取消", "Cancel"))
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
        let mode: ModelRemovalMode = response == .alertFirstButtonReturn ? .permanentDelete : .moveToTrash

        do {
            let result = try ModelStorageManager.uninstall(model, ocrBasePath: settings.ocrBasePath, transcribeBasePath: settings.transcribeBasePath, mode: mode)
            refreshInstalled()
            let role = model.role
            if settings.previousModelID(for: role)?.lowercased() == model.id.lowercased() {
                settings.setPreviousModelID(nil, for: role)
            }
            if active {
                settings.setSelectedModelID(replacementID(for: role), for: role)
                onSelectionChanged()
            }
            let verb = result.movedToTrash ? t("已移到废纸篓", "Moved to Trash") : t("已删除", "Deleted")
            uiState.modelUninstallMessage = t("\(verb)：\(displayName)（释放 \(result.formattedReclaimedSize)）", "\(verb): \(displayName) (freed \(result.formattedReclaimedSize))")
        } catch {
            uiState.modelUninstallMessage = t("删除失败：\(error.localizedDescription)", "Delete failed: \(error.localizedDescription)")
        }
    }

    /// After the model in use is deleted: the previous version, another installed model, the system one, or off.
    private func replacementID(for role: ModelRole) -> String {
        let installed = uiState.installedModels.models(for: role)
        if let previous = settings.previousModelID(for: role), installed.contains(where: { $0.id.lowercased() == previous.lowercased() }) {
            return previous
        }
        if let first = installed.first(where: { $0.location != .previousVersion }) ?? installed.first {
            return first.id
        }
        if let system = role.systemFallbackID { return system }
        return role.isOptional ? "" : ModelCatalog.defaultModelID(for: role)
    }

    // MARK: - Formatting

    static func sizeText(_ mb: Int) -> String {
        mb >= 1024 ? String(format: "%.1f GB", Double(mb) / 1024) : "\(mb) MB"
    }

    static func formatCount(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fk", Double(count) / 1_000) }
        return "\(count)"
    }
}
