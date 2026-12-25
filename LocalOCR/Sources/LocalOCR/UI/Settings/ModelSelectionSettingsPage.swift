import AppKit
import LocalOCRCore
import SwiftUI

/// Dedicated Settings page for choosing which installed model each role actively uses.
/// Downloading, live discovery, and benchmark comparison live in `ModelLibrarySettingsPage`.
struct ModelSelectionSettingsPage: View {
    @Bindable var settings: AppSettings
    let uiState: UIInteractionState
    let noticeCenter: ModelNoticeCenter
    let onSelectionChanged: () -> Void

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private static let pickerWidth: CGFloat = 290

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            if !noticeCenter.notices.isEmpty {
                noticesCard
            }
            inUseCard.searchTarget(t("正在使用的模型", "Models in use"))
            installedOverviewCard.searchTarget(t("已安装模型概览", "Installed overview"))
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
        let currentID = settings.selectedModelID(for: role)
        let bench: ResolvedModelBenchmark? = currentID.isEmpty ? nil : ModelBenchmarkCatalog.benchmark(
            role: role,
            modelID: currentID,
            displayName: ModelCatalog.entry(id: currentID)?.displayName ?? "",
            in: ModelBenchmarkCatalog.document
        )
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            SettingsRow(role.localizedTitle(lang), help: usedInLine(role)) {
                if role.isComingSoon {
                    TagLabel(t("即将推出", "Coming soon"))
                } else {
                    HStack(spacing: DS.Space.s) {
                        Picker("", selection: selectionBinding(role)) {
                            ForEach(pickerChoices(for: role), id: \.id) { choice in
                                Text(choice.label).tag(choice.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: Self.pickerWidth, alignment: .trailing)

                        Button(t("下载…", "Browse…")) {
                            uiState.openModelLibrary(role: role)
                        }
                        .controlSize(.small)
                    }
                }
            }
            if let bench {
                HStack(spacing: DS.Space.s) {
                    TagLabel(bench.badgeText(lang), color: .cyan)
                    if bench.isQuantizedBaseReference {
                        Text(t("基于原版基准", "Base-weight score"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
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
        return model.sizeMB > 0 ? "\(name)（\(ModelLibrarySettingsPage.sizeText(model.sizeMB))）" : name
    }

    // MARK: - Installed overview

    private var installedOverviewCard: some View {
        let installed = uiState.installedModels.all
        let current = installed.filter { $0.location != .previousVersion }
        let previous = installed.filter { $0.location == .previousVersion }
        let totalMB = installed.reduce(0) { $0 + $1.sizeMB }

        return SettingsCard(t("已安装模型概览", "Installed overview"), accessory: {
            Button(t("前往模型下载", "Open Model Library")) {
                uiState.selectedSettingsTab = .modelLibrary
            }
            .controlSize(.small)
        }) {
            ReadoutPanel {
                ReadoutRow(t("模型文件夹", "Model folder"), value: settings.modelsDirectoryURL.path, monospaced: true, selectable: true)
                ReadoutRow(t("已占用", "Disk use"), value: previous.isEmpty
                    ? t("\(ModelLibrarySettingsPage.sizeText(totalMB)) · \(current.count) 个模型", "\(ModelLibrarySettingsPage.sizeText(totalMB)) · \(current.count) models")
                    : t("\(ModelLibrarySettingsPage.sizeText(totalMB)) · \(current.count) 个模型，\(previous.count) 个旧版本", "\(ModelLibrarySettingsPage.sizeText(totalMB)) · \(current.count) models, \(previous.count) previous versions"))
            }
        }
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

    private func openFolder(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}
