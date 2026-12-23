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
                capabilityTabs
                capabilityActions
                ForEach(activeCapability.roles) { role in
                    GroupDivider()
                    roleGroup(role)
                }
                GroupDivider()
                repoField
                progressFooter
                if let line = uiState.modelUninstallMessage ?? updateChecker.lastCheckMessage ?? uiState.catalogDiscovery.lastStatusMessage {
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
                        Text("\(count.installed)/\(count.total)")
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

    private func capabilityCount(_ capability: ModelCapability) -> (installed: Int, total: Int) {
        var installed = 0
        var total = 0
        for role in capability.roles where !role.isComingSoon {
            let items = allItems(for: role, criteria: ModelFilterCriteria())
            total += items.count
            installed += items.filter { isInstalled($0) }.count
        }
        return (installed, total)
    }

    // MARK: Role group

    private func roleGroup(_ role: ModelRole) -> some View {
        let all = allItems(for: role, criteria: ModelFilterCriteria())
        let showsFilters = all.count > Self.filterThreshold
        let items = showsFilters ? allItems(for: role, criteria: uiState.filter(for: role)) : all
        let system = ModelCatalog.systemEntry(for: role)
        let kept = uiState.installedModels.models(for: role).filter { $0.location == .previousVersion }
        let roleUpgrades = updateChecker.upgrades(for: role)

        return VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Text(role.localizedTitle(lang)).font(.subheadline.weight(.semibold))
                if !role.isComingSoon {
                    TagLabel("\(all.filter { isInstalled($0) }.count)/\(all.count)")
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
                    filterBar(role, items: all)
                }
                VStack(alignment: .leading, spacing: 0) {
                    let rows = rowsFor(system: system, items: items, kept: kept)
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider() }
                        switch row {
                        case .entry(let entry): entryRow(entry)
                        case .kept(let model): keptRow(model)
                        }
                    }
                    if rows.isEmpty {
                        HelpText(t("没有符合筛选的模型", "No models match the filters"))
                            .padding(.vertical, DS.Space.s)
                    }
                }
            }
        }
    }

    private enum GroupRow: Identifiable {
        case entry(ModelEntry)
        case kept(DiscoveredModel)
        var id: String {
            switch self {
            case .entry(let e): "e:" + e.id
            case .kept(let m): "k:" + m.id
            }
        }
    }

    private func rowsFor(system: ModelEntry?, items: [ModelEntry], kept: [DiscoveredModel]) -> [GroupRow] {
        var rows: [GroupRow] = []
        if let system { rows.append(.entry(system)) }
        rows += items.map { .entry($0) }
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

    private func isInstalled(_ entry: ModelEntry) -> Bool {
        entry.isSystem || uiState.installedModels.contains(id: entry.id)
    }

    private func isActive(_ id: String, role: ModelRole) -> Bool {
        settings.selectedModelID(for: role).lowercased() == id.lowercased()
    }

    // MARK: Rows

    private func entryRow(_ entry: ModelEntry) -> some View {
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
                    TagLabel(entry.runtime.tagTitle(lang), color: entry.isSystem ? .green : .secondary)
                    if !entry.isSystem && !entry.sizeDescription.isEmpty {
                        TagLabel(entry.parameterLabel.isEmpty ? entry.sizeDescription : "\(entry.parameterLabel) · \(entry.sizeDescription)")
                    }
                    if compat == .recommended && !entry.isSystem {
                        TagLabel(t("本机推荐", "Recommended"), color: .accentColor)
                    }
                    if let notice = entry.localizedLicenseNotice(lang) {
                        TagLabel(t("需自行下载 · \(notice)", "Download yourself · \(notice)"), color: .orange)
                    }
                    if entry.isLiveDiscovered {
                        TagLabel(t("在线找到", "Found online"), color: .cyan)
                    }
                    if let dl = entry.downloadsCount, dl > 0 {
                        Text("↓ \(Self.formatCount(dl))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(entry.localizedDescription(lang))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
        }
    }

    // MARK: Repo field & progress

    private var repoField: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.s) {
                TextField(t("Hugging Face 仓库名，如 org/model", "Hugging Face repo, e.g. org/model"), text: Binding(
                    get: { uiState.customRepoInput },
                    set: { uiState.customRepoInput = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                Button(t("下载这个仓库", "Download repo")) {
                    installer.startRepo(uiState.customRepoInput, settings: settings) { _ in
                        refreshInstalled()
                    }
                }
                .disabled(isBusy || uiState.customRepoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HelpText(t("会先看文件格式，本 App 用不了的格式不会下载", "Files are checked first; formats the app can't run aren't downloaded"))
        }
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
