import AppKit
import LocalOCRCore
import SwiftUI

/// Dedicated Settings page for browsing, comparing third-party benchmarks, downloading,
/// updating, and uninstalling models via a two-level Capability -> Role drill-down.
struct ModelLibrarySettingsPage: View {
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
    /// Families shown before "显示全部".
    private static let firstFamilies = 15

    private var activeCapability: ModelCapability { uiState.selectedModelCapability }
    private var activeRole: ModelRole {
        if uiState.selectedModelRole.capability == activeCapability {
            return uiState.selectedModelRole
        }
        return activeCapability.roles.first ?? .fineOCR
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            if !noticeCenter.notices.isEmpty {
                noticesCard
            }
            libraryCard.searchTarget(t("全部模型", "All models"))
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

    // MARK: - All models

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
                listFreshnessLine
                capabilityTabs
                roleTabs
                GroupDivider()
                roleToolbarAndSources
                roleContent(activeRole)
                GroupDivider()
                addModelField
                progressFooter
                if let line = uiState.modelUninstallMessage ?? updateChecker.lastCheckMessage {
                    HelpText(line)
                }
            }
        }
    }

    // MARK: - Level 1: Capability tabs

    private var capabilityTabs: some View {
        WrappingFlowLayout(horizontalSpacing: DS.Space.s, verticalSpacing: DS.Space.s) {
            ForEach(ModelCapability.allCases) { capability in
                let selected = capability == activeCapability
                let count = capabilityCount(capability)
                Button {
                    uiState.selectModelCapability(capability)
                } label: {
                    HStack(spacing: DS.Space.s) {
                        Image(systemName: selected ? "checkmark" : capability.systemImage)
                        Text(capability.localizedTitle(lang))
                            .lineLimit(1)
                            .fixedSize()
                        Text(t("已装 \(count.installed) · 可用 \(count.usable)", "\(count.installed) / \(count.usable)"))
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
        .accessibilityLabel(Text(t("模型类别", "Model capability")))
    }

    // MARK: - Level 2: Sub-role tabs

    private var roleTabs: some View {
        WrappingFlowLayout(horizontalSpacing: DS.Space.s, verticalSpacing: DS.Space.xs) {
            ForEach(activeCapability.roles) { role in
                let selected = role == activeRole
                let counts = roleCounts(role)
                let hasUpgrade = !updateChecker.upgrades(for: role).isEmpty
                Button {
                    uiState.selectedModelRole = role
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.caption2.weight(.semibold))
                        }
                        Text(role.localizedTitle(lang))
                            .lineLimit(1)
                            .fixedSize()
                        if !role.isComingSoon {
                            Text("\(counts.installed)/\(counts.usable)")
                                .font(.caption2.monospacedDigit())
                                .opacity(0.72)
                        }
                        if hasUpgrade {
                            Circle().fill(Color.red).frame(width: 6, height: 6)
                                .accessibilityLabel(Text(t("有更新", "Updates available")))
                        }
                    }
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .padding(.horizontal, DS.Space.s)
                    .padding(.vertical, DS.Space.xs)
                    .contentShape(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
                }
                .buttonStyle(OptionButtonStyle(selected: selected))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(t("细分角色", "Model role")))
    }

    // MARK: - Role Header, Sort & Leaderboard Links

    private var roleToolbarAndSources: some View {
        let role = activeRole
        let upgrades = updateChecker.upgrades(for: role)
        let sources = ModelBenchmarkCatalog.primarySources(for: role)

        return VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Text(role.localizedTitle(lang))
                    .font(.subheadline.weight(.semibold))
                if role.isOptional && !role.isComingSoon {
                    TagLabel(t("可以不用", "Optional"))
                }
                Spacer(minLength: DS.Space.s)
                if !role.isComingSoon {
                    Picker("", selection: Binding(
                        get: { uiState.modelSortMode },
                        set: { uiState.modelSortMode = $0 }
                    )) {
                        ForEach(ModelSortMode.allCases) { mode in
                            Text(mode.localizedTitle(lang)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()

                    if !upgrades.isEmpty {
                        Button(t("更新（\(upgrades.count)）", "Update (\(upgrades.count))")) {
                            installUpgrades(upgrades)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                        .disabled(isBusy)
                    }
                    Button(updateChecker.checkingRole == role ? t("检查中…", "Checking…") : t("检查更新", "Check updates")) {
                        checkUpdates(roles: [role])
                    }
                    .controlSize(.small)
                    .disabled(updateChecker.isChecking)
                }
            }

            HStack(spacing: DS.Space.s) {
                HelpText(usedInLine(role))
                Spacer(minLength: DS.Space.s)
                if !sources.isEmpty {
                    HStack(spacing: DS.Space.xs) {
                        Text(t("榜单：", "Benchmarks:"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach(sources) { src in
                            if let url = src.linkURL {
                                Link(destination: url) {
                                    HStack(spacing: DS.Space.xs) {
                                        Text(src.name.text(lang))
                                        Image(systemName: "arrow.up.right")
                                            .font(.caption2)
                                    }
                                    .font(.caption2.weight(.medium))
                                }
                                .help(src.summary.text(lang))
                            }
                        }
                    }
                }
            }
        }
    }

    private func usedInLine(_ role: ModelRole) -> String {
        t("用在：", "Used in: ") + role.localizedUsedIn(lang)
    }

    private func capabilityCount(_ capability: ModelCapability) -> (installed: Int, usable: Int) {
        var installed = 0
        var usable = 0
        for role in capability.roles where !role.isComingSoon {
            let c = roleCounts(role)
            installed += c.installed
            usable += c.usable
        }
        return (installed, usable)
    }

    private func roleCounts(_ role: ModelRole) -> (installed: Int, usable: Int) {
        let info = listing(for: role, criteria: ModelFilterCriteria())
        return (info.installedCount, info.usableCount)
    }

    @ViewBuilder
    private var listFreshnessLine: some View {
        let discovery = uiState.catalogDiscovery
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            if discovery.isRefreshing {
                HelpText(t("正在同步 Hugging Face 与评分榜单…", "Syncing Hugging Face and benchmarks…"))
            } else if let date = discovery.lastRefreshedAt {
                HelpText(t(
                    "列表更新于 \(Self.dateText(date))，每天打开自动刷新",
                    "Updated \(Self.dateText(date)); refreshes daily when opened"
                ))
            } else {
                HelpText(t("尚未同步在线列表，暂显示内置推荐模型", "Online list not synced yet; showing built-in picks"))
            }
            if !discovery.incompleteRoles.isEmpty {
                let names = discovery.incompleteRoles.sorted { $0.rawValue < $1.rawValue }.map { $0.localizedTitle(lang) }.joined(separator: "、")
                StatusLine(t("可能不完整：\(names)", "May be incomplete: \(names)"), kind: .warning)
            } else if let error = discovery.lastError {
                StatusLine(t("列表可能不完整：", "List may be incomplete: ") + error, kind: .warning)
            }
        }
    }

    static func dateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }

    // MARK: - Role listing & sorting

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
        let usableAll = groups.filter { $0.isUsable || $0.variants.contains(where: isInstalled) }
        let sortedUsable = sortFamilies(usableAll)
        let other = groups.filter { !($0.isUsable || $0.variants.contains(where: isInstalled)) }
        let system = ModelCatalog.systemEntry(for: role) != nil ? 1 : 0
        return RoleListing(
            families: sortedUsable,
            unsupported: other,
            installedCount: items.filter { isInstalled($0) }.count + system,
            usableCount: sortedUsable.count + system,
            totalEntries: items.count
        )
    }

    private func sortFamilies(_ groups: [ModelFamilyGroup]) -> [ModelFamilyGroup] {
        switch uiState.modelSortMode {
        case .recommended:
            let installedFirst = groups.filter { $0.variants.contains(where: isInstalled) }
            let rest = groups.filter { !$0.variants.contains(where: isInstalled) }
            return installedFirst + rest.filter { !$0.representative.generalPurpose } + rest.filter(\.representative.generalPurpose)
        case .benchmark:
            return groups.sorted { lhs, rhs in
                let ls = bestBenchmarkScore(lhs) ?? -1
                let rs = bestBenchmarkScore(rhs) ?? -1
                if ls != rs { return ls > rs }
                return (lhs.variants.compactMap(\.downloadsCount).max() ?? 0) > (rhs.variants.compactMap(\.downloadsCount).max() ?? 0)
            }
        case .downloads:
            return groups.sorted { lhs, rhs in
                let ld = lhs.variants.compactMap(\.downloadsCount).max() ?? 0
                let rd = rhs.variants.compactMap(\.downloadsCount).max() ?? 0
                if ld != rd { return ld > rd }
                return (bestBenchmarkScore(lhs) ?? -1) > (bestBenchmarkScore(rhs) ?? -1)
            }
        case .smallest:
            return groups.sorted { lhs, rhs in
                let lmb = approximateSizeMB(shownVariant(lhs))
                let rmb = approximateSizeMB(shownVariant(rhs))
                if lmb != rmb { return lmb < rmb }
                return (bestBenchmarkScore(lhs) ?? -1) > (bestBenchmarkScore(rhs) ?? -1)
            }
        }
    }

    private func bestBenchmarkScore(_ family: ModelFamilyGroup) -> Double? {
        family.variants.compactMap { ModelBenchmarkCatalog.benchmark(for: $0)?.entry.primaryScore }.max()
    }

    private func approximateSizeMB(_ entry: ModelEntry) -> Int {
        if let gb = entry.estimatedDiskGB { return Int((gb * 1024).rounded()) }
        let raw = entry.sizeDescription.lowercased()
        let digits = raw.filter { $0.isNumber || $0 == "." }
        guard let val = Double(digits), val > 0 else { return .max }
        return raw.contains("gb") ? Int((val * 1024).rounded()) : Int(val.rounded())
    }

    private func shownVariant(_ family: ModelFamilyGroup) -> ModelEntry {
        if let picked = uiState.modelVariantChoice[family.key],
           let entry = family.variants.first(where: { $0.id.lowercased() == picked.lowercased() }) {
            return entry
        }
        if let active = family.variants.first(where: { isActive($0.id, role: $0.role) }) { return active }
        return family.variants.first(where: isInstalled) ?? family.representative
    }

    @ViewBuilder
    private func roleContent(_ role: ModelRole) -> some View {
        let full = listing(for: role, criteria: ModelFilterCriteria())
        let showsFilters = full.totalEntries > Self.filterThreshold
        let criteria = uiState.filter(for: role)
        let shown = showsFilters && criteria.isActive ? listing(for: role, criteria: criteria) : full
        let system = ModelCatalog.systemEntry(for: role)
        let kept = uiState.installedModels.models(for: role).filter { $0.location == .previousVersion }
        let showAll = uiState.modelShowAll.contains(role) || criteria.isActive
        let families = showAll ? shown.families : Array(shown.families.prefix(Self.firstFamilies))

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
            if uiState.modelSortMode == .recommended {
                let general = family.representative.generalPurpose && !family.variants.contains(where: isInstalled)
                let previousGeneral = index > 0 && families[index - 1].representative.generalPurpose && !families[index - 1].variants.contains(where: isInstalled)
                if general && !previousGeneral && index > 0 {
                    rows.append(.heading(t("以下是通用看图模型，非专为文字识别训练", "General vision models below")))
                }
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

    // MARK: - Not supported yet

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
                    Text(t("Hugging Face 上也有，但当前无法运行", "Also on Hugging Face; not runnable yet"))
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
        return HStack(alignment: .top, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.s) {
                    Text(entry.localizedName(lang))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let dl = family.variants.compactMap(\.downloadsCount).max(), dl > 0 {
                        Text("↓ \(Self.formatCount(dl))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if family.variants.count > 1 {
                        TagLabel(t("\(family.variants.count) 个版本", "\(family.variants.count) versions"))
                    }
                }
                Text(entry.support.localizedReason(lang) ?? entry.support.localizedTitle(lang))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DS.Space.s)
            Button(t("打开页面", "Open page")) {
                openModelPage(entry)
            }
            .controlSize(.small)
        }
        .padding(.vertical, DS.Space.s)
    }

    private func openModelPage(_ entry: ModelEntry) {
        if let url = URL(string: "https://huggingface.co/\(entry.id)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Live search

    @ViewBuilder
    private func searchResultsSection(_ role: ModelRole) -> some View {
        if uiState.catalogDiscovery.searchingRole == role {
            ProgressView().controlSize(.small).padding(.vertical, DS.Space.xs)
        } else if let results = uiState.catalogDiscovery.searchResults[role], !results.isEmpty {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack {
                    HelpText(t("Hugging Face 搜索结果（\(results.count)）", "Hugging Face results (\(results.count))"))
                    Spacer()
                    Button(t("清除搜索结果", "Clear")) {
                        uiState.catalogDiscovery.clearSearch(role: role)
                    }
                    .controlSize(.mini)
                }
                ForEach(Array(results.prefix(12).enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Divider() }
                    entryRow(entry, family: nil)
                }
            }
            .padding(DS.Space.s)
            .insetPanel()
        }
    }

    // MARK: - Rows & Benchmark badge

    private func isInstalled(_ entry: ModelEntry) -> Bool {
        entry.isSystem || uiState.installedModels.contains(id: entry.id)
    }

    private func isActive(_ id: String, role: ModelRole) -> Bool {
        settings.selectedModelID(for: role).lowercased() == id.lowercased()
    }

    @ViewBuilder
    private func benchmarkBadge(for entry: ModelEntry) -> some View {
        if let bench = ModelBenchmarkCatalog.benchmark(for: entry) {
            Button {
                uiState.activeBenchmarkPopoverModelID = entry.id
            } label: {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "chart.bar.fill")
                        .font(.caption2)
                    Text(bench.badgeText(lang))
                        .font(.caption2.weight(.medium).monospacedDigit())
                }
                .padding(.horizontal, DS.Space.s)
                .padding(.vertical, DS.Space.xs)
                .background(Color.cyan.opacity(0.14), in: Capsule())
                .foregroundStyle(.cyan)
            }
            .buttonStyle(.plain)
            .help(t("查看第三方评分详情", "Inspect benchmark details"))
            .popover(isPresented: Binding(
                get: { uiState.activeBenchmarkPopoverModelID == entry.id },
                set: { if !$0 && uiState.activeBenchmarkPopoverModelID == entry.id { uiState.activeBenchmarkPopoverModelID = nil } }
            )) {
                benchmarkPopoverContent(bench: bench, entry: entry)
            }
        }
    }

    private func benchmarkPopoverContent(bench: ResolvedModelBenchmark, entry: ModelEntry) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text(entry.localizedName(lang))
                .font(.callout.weight(.semibold))
            ReadoutPanel {
                ReadoutRow(
                    bench.entry.primaryMetric.label.text(lang),
                    value: bench.entry.primaryMetric.value,
                    monospaced: true
                )
                ForEach(Array((bench.entry.secondaryMetrics ?? []).enumerated()), id: \.offset) { _, sec in
                    ReadoutRow(sec.label.text(lang), value: sec.value, monospaced: true)
                }
                ReadoutRow(t("更新日期", "Updated"), value: bench.entry.updated, monospaced: true)
            }
            if bench.isQuantizedBaseReference {
                Text(t("该量化版的分数参考自原版权重评测。", "Score reflects the unquantized base weights."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(bench.primarySource.summary.text(lang))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DS.Space.s) {
                ForEach(bench.allSources) { src in
                    if let url = src.linkURL {
                        Link(destination: url) {
                            Label(t("打开 \(src.name.text(lang))", "Open \(src.name.text(lang))"), systemImage: "arrow.up.right.square")
                                .font(.caption)
                        }
                    }
                }
            }
        }
        .padding(DS.Space.m)
        .frame(width: 300)
    }

    private func speechNote(_ entry: ModelEntry) -> String? {
        guard entry.role == .transcribe, !entry.isSystem else { return nil }
        if entry.runtime == .whisperCpp {
            return t("支持术语提示和逐词时间", "Uses term hints and word timings")
        }
        let alignerInstalled = !settings.selectedWordTimesModel.isEmpty && !uiState.installedModels.models(for: .wordTimes).isEmpty
        if alignerInstalled {
            return t("需要逐词时间时配合对齐模型使用", "Pairs with the aligner for word timings")
        }
        return t("不自带逐词时间，区分说话人时自动换回 Whisper", "No word timings; speaker labels fall back to Whisper")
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
                    benchmarkBadge(for: entry)
                    if compat == .recommended && !entry.isSystem && entry.licenseNotice == nil {
                        TagLabel(t("本机推荐", "Recommended"), color: .accentColor)
                    }
                    if let notice = entry.localizedLicenseNotice(lang) {
                        TagLabel(t("需自行下载 · \(notice)", "Download yourself · \(notice)"), color: .orange)
                    }
                    if installed && !entry.isSystem {
                        TagLabel(t("本机试运行通过", "Ran on this Mac"), color: .green)
                    } else if entry.isLiveDiscovered && entry.support.isInstallable {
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
                    if active {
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

    @ViewBuilder
    private func variantMenu(_ family: ModelFamilyGroup, shown: ModelEntry) -> some View {
        let usable = family.variants.filter { $0.support.isInstallable || isInstalled($0) }
        if usable.count > 1 {
            Menu {
                ForEach(usable, id: \.id) { variant in
                    let selected = variant.id.lowercased() == shown.id.lowercased()
                    Button {
                        uiState.modelVariantChoice[family.key] = variant.id
                    } label: {
                        let label = "\(variant.parameterLabel.isEmpty ? variant.sizeDescription : "\(variant.parameterLabel) · \(variant.sizeDescription)") — \(variant.id)"
                        Text((selected ? "✓ " : "") + label)
                    }
                }
            } label: {
                Text(t("\(usable.count) 个版本", "\(usable.count) versions"))
                    .font(.caption2)
            }
            .menuStyle(.borderedButton)
            .controlSize(.mini)
            .fixedSize()
        }
    }

    private func keptRow(_ model: DiscoveredModel) -> some View {
        HStack(spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.s) {
                    Text(t("上一个版本：", "Previous: ") + model.displayName)
                        .font(.callout)
                    TagLabel(Self.sizeText(model.sizeMB))
                }
                Text(model.id)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            HStack(spacing: DS.Space.s) {
                if isActive(model.id, role: model.role) {
                    TagLabel(t("正在使用", "In use"), color: .green)
                } else {
                    Button(t("改回", "Restore")) { use(model.id, role: model.role) }
                        .controlSize(.small)
                }
                fileButtons(model, displayName: model.displayName)
            }
        }
        .padding(.vertical, DS.Space.s)
    }

    private func fileButtons(_ model: DiscoveredModel, displayName: String) -> some View {
        HStack(spacing: DS.Space.xs) {
            Button {
                let url = URL(fileURLWithPath: model.path)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Image(systemName: "folder")
            }
            .controlSize(.small)
            .help(t("在 Finder 中显示", "Show in Finder"))

            Button(role: .destructive) {
                confirmAndUninstall(model, displayName: displayName)
            } label: {
                Image(systemName: "trash")
            }
            .controlSize(.small)
            .help(t("删除这个模型", "Delete this model"))
        }
    }

    // MARK: - Filters (only for big groups)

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

    // MARK: - Repo field & progress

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

    static func sizeText(_ mb: Int) -> String {
        mb >= 1024 ? String(format: "%.1f GB", Double(mb) / 1024) : "\(mb) MB"
    }

    static func formatCount(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fk", Double(count) / 1_000) }
        return "\(count)"
    }
}
