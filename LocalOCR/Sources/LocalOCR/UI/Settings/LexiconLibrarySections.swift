import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

/// 场景预设 and 我的词库: list management for things the user owns, each one a file in the library.
extension LexiconBrowserView {
    // MARK: - Scene presets

    var presetsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            card(title: t("场景预设", "Scene presets"), info: t("一个场景保存一组「这次用的词」，也可以连同领域词的勾选一起保存。换会议或项目时切换场景即可。", "A scene saves a set of this job's terms, optionally with the domain checks. Switch scenes when you change meeting or project.")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        HelpText(t("每个场景是资料库里的一个文件", "Each scene is one file in the library"))
                        InfoButton(t("每个场景是资料库「Scene Presets」里的一个 JSON 文件，可以在 Finder 里复制、发给别人或直接编辑，回到 App 时自动重新读取。", "Each scene is one JSON file in Library/Scene Presets; copy, share or edit it in Finder and the app reloads it."))
                        Spacer()
                        Button(t("导入…", "Import…")) { importScenePreset() }
                            .controlSize(.small)
                        Button(t("打开文件夹", "Open folder")) { UserLibrary.openFolder(lexiconStore.scenePresetsDirectoryURL) }
                            .controlSize(.small)
                    }
                    HStack(spacing: 8) {
                        TextField(t("新预设名称", "New preset name"), text: Binding(get: { state.newPresetName }, set: { state.newPresetName = $0 }))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 220)
                        Toggle(t("连同领域词的勾选", "Include domain checks"), isOn: Binding(get: { state.newPresetIncludesSelection }, set: { state.newPresetIncludesSelection = $0 }))
                            .toggleStyle(.checkbox)
                            .font(.caption)
                        Button(t("用当前本次专属词新建", "New from current terms")) {
                            let preset = lexiconStore.createScenePreset(name: state.newPresetName, sessionTerms: settings.subtitleCustomHotwords, includeSelection: state.newPresetIncludesSelection)
                            state.newPresetName = ""
                            beginEditing(preset)
                        }
                        .controlSize(.small)
                        Button(t("新建空白", "New empty")) {
                            let preset = lexiconStore.createScenePreset(name: state.newPresetName, sessionTerms: "", includeSelection: false)
                            state.newPresetName = ""
                            beginEditing(preset)
                        }
                        .controlSize(.small)
                    }
                    if !lexiconStore.unreadablePresetFiles.isEmpty {
                        Text(t("有 \(lexiconStore.unreadablePresetFiles.count) 个文件读不出来（格式不对）：\(lexiconStore.unreadablePresetFiles.map(\.lastPathComponent).joined(separator: "、"))", "\(lexiconStore.unreadablePresetFiles.count) unreadable files: \(lexiconStore.unreadablePresetFiles.map(\.lastPathComponent).joined(separator: ", "))"))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if lexiconStore.scenePresets.isEmpty {
                        emptyNote(t("还没有场景预设。把一次会议或一个项目常用的人名、产品名写进「这次用的词」，然后在这里新建。", "No presets yet."))
                    } else {
                        VStack(spacing: 8) {
                            ForEach(lexiconStore.scenePresets) { preset in
                                presetRow(preset)
                            }
                        }
                    }
                }
            }
        }
    }

    private func beginEditing(_ preset: ScenePreset) {
        state.editingPresetID = preset.id
        state.presetDraftName = preset.name
        state.presetDraftTerms = preset.sessionTerms
        state.presetDraftNote = preset.note
    }

    @ViewBuilder
    private func presetRow(_ preset: ScenePreset) -> some View {
        let active = lexiconStore.activeScenePresetID == preset.id
        if state.editingPresetID == preset.id {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField(t("名称", "Name"), text: Binding(get: { state.presetDraftName }, set: { state.presetDraftName = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)
                    TextField(t("备注（可选）", "Note (optional)"), text: Binding(get: { state.presetDraftNote }, set: { state.presetDraftNote = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
                TextEditor(text: Binding(get: { state.presetDraftTerms }, set: { state.presetDraftTerms = $0 }))
                    .font(.callout)
                    .frame(height: 90)
                    .padding(4)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                HStack(spacing: 8) {
                    if preset.selection != nil {
                        Button(t("去掉保存的勾选", "Drop saved checks")) {
                            lexiconStore.updateScenePreset(preset.id, selection: .some(nil))
                        }
                        .controlSize(.small)
                    }
                    Button(preset.selection == nil ? t("把当前领域词的勾选存进来", "Save current domain checks") : t("用当前领域词的勾选替换", "Replace with current domain checks")) {
                        lexiconStore.updateScenePreset(preset.id, selection: .some(lexiconStore.selection))
                    }
                    .controlSize(.small)
                    Spacer()
                    Button(t("取消", "Cancel")) { state.editingPresetID = nil }
                        .controlSize(.small)
                    Button(t("保存", "Save")) {
                        lexiconStore.updateScenePreset(preset.id, name: state.presetDraftName, sessionTerms: state.presetDraftTerms, note: state.presetDraftNote)
                        state.editingPresetID = nil
                        if active { settings.subtitleCustomHotwords = state.presetDraftTerms }
                        actions.note(t("已保存「\(state.presetDraftName)」", "Saved"))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(12)
            .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        } else {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: active ? "checkmark.circle.fill" : "square.stack.3d.up")
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(preset.name).font(.callout.weight(.medium))
                        if active {
                            Text(t("正在使用", "Active")).font(.caption2).padding(.horizontal, 4).background(Color.accentColor.opacity(0.15), in: Capsule())
                        }
                        if preset.selection != nil {
                            Text(t("含领域词勾选", "with domain checks")).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Text(preset.sessionTerms.isEmpty ? t("（没有本次专属词）", "(no session terms)") : preset.sessionTerms.replacingOccurrences(of: "\n", with: "，"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Text(t("\(preset.sessionTermCount) 个词 · 更新于 \(preset.updatedAt.formatted(date: .abbreviated, time: .shortened))\(preset.note.isEmpty ? "" : " · \(preset.note)")", "\(preset.sessionTermCount) terms · updated \(preset.updatedAt.formatted(date: .abbreviated, time: .shortened))"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button(active ? t("已在用", "In use") : t("使用", "Use")) { applyScene(preset.id) }
                    .controlSize(.small)
                    .disabled(active)
                Button(t("编辑", "Edit")) { beginEditing(preset) }
                    .controlSize(.small)
                Menu {
                    Button(t("用当前本次专属词更新", "Update with current terms")) {
                        lexiconStore.overwriteScenePreset(preset.id, sessionTerms: settings.subtitleCustomHotwords)
                        actions.note(t("已更新「\(preset.name)」", "Updated"))
                    }
                    Button(t("复制一份", "Duplicate")) { _ = lexiconStore.duplicateScenePreset(preset.id) }
                    Divider()
                    Button(t("在 Finder 中显示", "Reveal in Finder")) {
                        if let url = lexiconStore.scenePresetFileURL(preset.id) { UserLibrary.reveal(url) }
                    }
                    Button(t("导出…", "Export…")) { exportScenePreset(preset) }
                    Divider()
                    Button(t("移到废纸篓…", "Move to Trash…"), role: .destructive) {
                        actions.confirm(
                            title: t("删除场景预设「\(preset.name)」？", "Delete preset \"\(preset.name)\"?"),
                            message: t("文件会移到废纸篓，可以撤销。", "The file goes to the Trash; you can undo."),
                            confirmTitle: t("移到废纸篓", "Move to Trash")
                        ) {
                            actions.offerUndo(lexiconStore.deleteScenePreset(preset.id))
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func importScenePreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        var names: [String] = []
        for url in panel.urls {
            do {
                names.append(try lexiconStore.importScenePreset(from: url).name)
            } catch {
                actions.note(t("「\(url.lastPathComponent)」导入失败：\(error.localizedDescription)", "Import failed: \(error.localizedDescription)"))
            }
        }
        if !names.isEmpty { actions.note(t("已导入：\(names.joined(separator: "、"))", "Imported: \(names.joined(separator: ", "))")) }
    }

    private func exportScenePreset(_ preset: ScenePreset) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(UserLibrary.safeFileStem(preset.name)).json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try lexiconStore.exportScenePreset(preset.id, to: url)
            actions.note(t("已导出到 \(url.lastPathComponent)", "Exported"))
        } catch {
            actions.note(error.localizedDescription)
        }
    }

    // MARK: - My lexicons

    var mineSection: some View {
        let profiles = glossaryStore.profiles
        let current = state.selectedGlossaryID.flatMap { glossaryStore.profile($0) } ?? profiles.first

        return VStack(alignment: .leading, spacing: 12) {
            card(title: t("我的词库", "My lexicons"), info: t("自己整理的术语表，可以带指定译法。每张表是资料库「My Lexicons」文件夹里的一个文件，可以在 Finder 里直接编辑。", "Your own term tables, optionally with fixed translations. Each is a file in the library's My Lexicons folder and can be edited in Finder.")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField(t("新词表名称", "New table name"), text: Binding(get: { state.newGlossaryName }, set: { state.newGlossaryName = $0 }))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 200)
                        Button(t("新建", "New")) {
                            let name = state.newGlossaryName.trimmingCharacters(in: .whitespaces)
                            let profile = glossaryStore.addProfile(name: name.isEmpty ? t("新词表", "New table") : name)
                            state.newGlossaryName = ""
                            state.selectedGlossaryID = profile.id
                            lexiconStore.ensureFresh()
                        }
                        .controlSize(.small)
                        Button(t("导入 CSV / JSON…", "Import CSV / JSON…")) { importGlossaryFile() }
                            .controlSize(.small)
                        Spacer()
                        Button(t("打开文件夹", "Open folder")) { glossaryStore.revealInFinder(nil) }
                            .controlSize(.small)
                    }
                    if !glossaryStore.unreadableFiles.isEmpty {
                        Text(t("有 \(glossaryStore.unreadableFiles.count) 个文件读不出来：\(glossaryStore.unreadableFiles.map(\.lastPathComponent).joined(separator: "、"))", "\(glossaryStore.unreadableFiles.count) unreadable files"))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    if profiles.isEmpty {
                        emptyNote(t("还没有自己的词表。新建一张，或导入 CSV（两列：术语, 译法）。", "No tables yet. Create one or import a CSV (term, translation)."))
                    } else {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(spacing: 4) {
                                ForEach(profiles) { profile in
                                    glossaryListRow(profile, selected: profile.id == current?.id)
                                }
                            }
                            .frame(width: 230)
                            if let current {
                                glossaryDetail(current)
                                    .frame(maxWidth: .infinity, alignment: .topLeading)
                            }
                        }
                    }
                }
            }
        }
    }

    private func glossaryListRow(_ profile: GlossaryProfile, selected: Bool) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { lexiconStore.isGlossarySelected(profile.id) },
                set: { lexiconStore.setGlossary(profile.id, selected: $0); onLexiconChanged() }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .help(t("参与领域词库", "Use in the lexicon"))
            Text(profile.name).lineLimit(1).truncationMode(.middle).help(profile.name)
            Spacer(minLength: 2)
            Text("\(profile.entries.count)").font(.caption2.monospacedDigit()).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(selected ? Color.accentColor : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
        .foregroundStyle(selected ? Color.white : Color.primary)
        .contentShape(Rectangle())
        .onTapGesture { state.selectedGlossaryID = profile.id }
    }

    private func glossaryDetail(_ profile: GlossaryProfile) -> some View {
        let query = state.glossarySearch.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = profile.entries.filter { query.isEmpty || $0.source.lowercased().contains(query) || $0.target.lowercased().contains(query) }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if state.glossaryNameEditingID == profile.id {
                    TextField("", text: Binding(get: { state.glossaryNameDraft }, set: { state.glossaryNameDraft = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)
                        .onSubmit { commitGlossaryRename(profile) }
                    Button(t("保存", "Save")) { commitGlossaryRename(profile) }
                        .controlSize(.small)
                } else {
                    Text(profile.name).font(.headline).lineLimit(1)
                    Button {
                        state.glossaryNameEditingID = profile.id
                        state.glossaryNameDraft = profile.name
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.borderless)
                    .help(t("重命名", "Rename"))
                }
                Spacer()
                Menu {
                    Button(t("复制一份", "Duplicate")) {
                        if let copy = glossaryStore.duplicateProfile(profile.id, copySuffix: t(" 副本", " copy")) {
                            state.selectedGlossaryID = copy.id
                        }
                    }
                    Divider()
                    Button(t("在 Finder 中显示", "Reveal in Finder")) { glossaryStore.revealInFinder(profile.id) }
                    Button(t("导出 CSV…", "Export CSV…")) { exportGlossary(profile, json: false) }
                    Button(t("导出 JSON…", "Export JSON…")) { exportGlossary(profile, json: true) }
                    Button(t("从 CSV 追加词条…", "Append from CSV…")) { appendGlossaryCSV(profile) }
                    Divider()
                    Button(t("移到废纸篓…", "Move to Trash…"), role: .destructive) {
                        actions.confirm(
                            title: t("删除词表「\(profile.name)」？", "Delete \"\(profile.name)\"?"),
                            message: t("这张表的 \(profile.entries.count) 个词条会随文件一起移到废纸篓，可以撤销。", "Its \(profile.entries.count) entries go to the Trash with the file; you can undo."),
                            confirmTitle: t("移到废纸篓", "Move to Trash")
                        ) {
                            actions.offerUndo(glossaryStore.deleteProfile(id: profile.id, message: t("已把词表「\(profile.name)」移到废纸篓", "Moved \"\(profile.name)\" to the Trash")))
                            state.selectedGlossaryID = nil
                            lexiconStore.ensureFresh()
                        }
                    }
                } label: {
                    Label(t("更多", "More"), systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            HStack(spacing: 8) {
                TextField(t("术语（原文）", "Term"), text: Binding(get: { state.newTermSource }, set: { state.newTermSource = $0 }))
                    .textFieldStyle(.roundedBorder)
                TextField(t("指定译法（可留空）", "Translation (optional)"), text: Binding(get: { state.newTermTarget }, set: { state.newTermTarget = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addGlossaryEntry(profile) }
                Button(t("添加", "Add")) { addGlossaryEntry(profile) }
                    .controlSize(.small)
                    .disabled(state.newTermSource.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
                TextField(t("在这张表里搜索…", "Search this table…"), text: Binding(get: { state.glossarySearch }, set: { state.glossarySearch = $0 }))
                    .textFieldStyle(.plain)
                    .font(.caption)
                Spacer()
                Text(t("\(rows.count) / \(profile.entries.count) 条", "\(rows.count) / \(profile.entries.count)"))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                if !query.isEmpty && !rows.isEmpty {
                    Button(t("删除这些结果", "Delete results")) {
                        actions.offerUndo(glossaryStore.removeEntries(profileID: profile.id, entryIDs: Set(rows.map(\.id)), message: t("已删除 \(rows.count) 个词条", "Deleted \(rows.count) entries")))
                    }
                    .controlSize(.small)
                }
            }

            ScrollView(.vertical) {
                LazyVStack(spacing: 4) {
                    ForEach(rows.prefix(500)) { entry in
                        glossaryEntryRow(profile, entry)
                    }
                }
            }
            .macOSInnerTextScrollGutter(leading: 0, trailing: 10)
            .frame(height: 300)
        }
    }

    @ViewBuilder
    private func glossaryEntryRow(_ profile: GlossaryProfile, _ entry: GlossaryEntry) -> some View {
        if state.editingGlossaryEntryID == entry.id {
            HStack(spacing: 8) {
                TextField("", text: Binding(get: { state.entryDraftSource }, set: { state.entryDraftSource = $0 }))
                    .textFieldStyle(.roundedBorder)
                TextField("", text: Binding(get: { state.entryDraftTarget }, set: { state.entryDraftTarget = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commitEntryEdit(profile, entry) }
                Button(t("保存", "Save")) { commitEntryEdit(profile, entry) }
                    .controlSize(.small)
                Button(t("取消", "Cancel")) { state.editingGlossaryEntryID = nil }
                    .controlSize(.small)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        } else {
            HStack(spacing: 8) {
                Text(entry.source).lineLimit(1)
                if !entry.target.isEmpty {
                    Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                    Text(entry.target).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button {
                    state.editingGlossaryEntryID = entry.id
                    state.entryDraftSource = entry.source
                    state.entryDraftTarget = entry.target
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                Button {
                    actions.offerUndo(glossaryStore.removeEntries(profileID: profile.id, entryIDs: [entry.id], message: t("已删除「\(entry.source)」", "Deleted \"\(entry.source)\"")))
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
            .font(.callout)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func commitGlossaryRename(_ profile: GlossaryProfile) {
        glossaryStore.renameProfile(profile.id, to: state.glossaryNameDraft)
        state.glossaryNameEditingID = nil
        lexiconStore.ensureFresh()
    }

    private func commitEntryEdit(_ profile: GlossaryProfile, _ entry: GlossaryEntry) {
        glossaryStore.updateEntry(profileID: profile.id, entryID: entry.id, source: state.entryDraftSource, target: state.entryDraftTarget)
        state.editingGlossaryEntryID = nil
        lexiconStore.ensureFresh()
    }

    private func addGlossaryEntry(_ profile: GlossaryProfile) {
        let source = state.newTermSource.trimmingCharacters(in: .whitespaces)
        guard !source.isEmpty else { return }
        glossaryStore.addEntry(profileID: profile.id, source: source, target: state.newTermTarget)
        state.newTermSource = ""
        state.newTermTarget = ""
        lexiconStore.ensureFresh()
    }

    private func importGlossaryFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .json, .plainText]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            do {
                let profile = try glossaryStore.importProfile(from: url)
                state.selectedGlossaryID = profile.id
                actions.note(t("已导入「\(profile.name)」\(profile.entries.count) 条", "Imported \"\(profile.name)\" (\(profile.entries.count))"))
            } catch {
                actions.note(t("「\(url.lastPathComponent)」导入失败：\(error.localizedDescription)", "Import failed: \(error.localizedDescription)"))
            }
        }
        lexiconStore.ensureFresh()
    }

    private func appendGlossaryCSV(_ profile: GlossaryProfile) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try glossaryStore.importCSV(from: url, into: profile.id)
            actions.note(t("已追加 \(count) 条", "Appended \(count)"))
            lexiconStore.ensureFresh()
        } catch {
            actions.note(error.localizedDescription)
        }
    }

    private func exportGlossary(_ profile: GlossaryProfile, json: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(UserLibrary.safeFileStem(profile.name)).\(json ? "json" : "csv")"
        panel.allowedContentTypes = [json ? .json : .commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if json {
                try glossaryStore.exportJSON(profileID: profile.id, to: url)
            } else {
                try glossaryStore.exportCSV(profileID: profile.id, to: url)
            }
            actions.note(t("已导出到 \(url.lastPathComponent)", "Exported"))
        } catch {
            actions.note(error.localizedDescription)
        }
    }
}
