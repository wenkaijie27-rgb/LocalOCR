import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct PicktypeFixPatchImportSheet: View {
    @Binding public var draftText: String
    public let errorMessage: String?
    public let lang: AppLanguage
    public let onParse: () -> Void
    public let onCancel: () -> Void

    public init(
        draftText: Binding<String>,
        errorMessage: String?,
        lang: AppLanguage,
        onParse: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self._draftText = draftText
        self.errorMessage = errorMessage
        self.lang = lang
        self.onParse = onParse
        self.onCancel = onCancel
    }

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    public var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: DS.Space.m) {
                Image(systemName: "wand.and.stars")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(t("导入 AI 修复建议", "Import AI Fix Proposal"))
                        .font(.headline)
                    Text(t("粘贴包含 JSON 代码块的 AI 回复或选择 .json 文件", "Paste an AI reply with a JSON block or choose a .json file"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(t("从文件选择…", "Open File…")) {
                    openJSONFile()
                }
                .controlSize(.small)
            }

            TextEditor(text: $draftText)
                .font(.caption.monospaced())
                .frame(minHeight: 200)
                .padding(DS.Space.xs)
                .background(
                    Color.primary.opacity(DS.Surface.fill),
                    in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                        .strokeBorder(Color.primary.opacity(DS.Surface.stroke), lineWidth: 1)
                }

            if let errorMessage, !errorMessage.isEmpty {
                StatusLine(errorMessage, kind: .warning)
            }

            HStack(spacing: DS.Space.s) {
                Button(t("取消", "Cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(t("解析并预览变更", "Parse & Preview Diff"), action: onParse)
                    .buttonStyle(.borderedProminent)
                    .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(DS.Space.xl)
        .frame(width: 560, height: 380)
    }

    private func openJSONFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json, .plainText]
        if panel.runModal() == .OK, let url = panel.url,
           let content = try? String(contentsOf: url, encoding: .utf8) {
            draftText = content
        }
    }
}

public struct PicktypeFixPatchPreviewSheet: View {
    public let preview: PicktypeFixPatchPreview
    public let lang: AppLanguage
    public let onApply: () -> Void
    public let onCancel: () -> Void

    public init(
        preview: PicktypeFixPatchPreview,
        lang: AppLanguage,
        onApply: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.preview = preview
        self.lang = lang
        self.onApply = onApply
        self.onCancel = onCancel
    }

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    public var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: DS.Space.m) {
                Image(systemName: "checklist")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(preview.document.summary ?? t("待审修复提案", "Fix Proposal Preview"))
                        .font(.headline)
                    Text("\(t("来源", "Source"))：\(preview.sourceLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let rationale = preview.document.rationale, !rationale.isEmpty {
                HelpText(rationale)
            }

            if !preview.warnings.isEmpty || !preview.rejectedFields.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    ForEach(preview.warnings, id: \.self) { warning in
                        StatusLine(warning, kind: .warning)
                    }
                    if !preview.rejectedFields.isEmpty {
                        Text("\(t("已拦截字段", "Blocked fields"))：\(preview.rejectedFields.joined(separator: ", "))")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.orange)
                    }
                }
                .padding(DS.Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
            }

            if preview.diffs.isEmpty {
                HelpText(t("没有需要修改的字段。", "No fields need changes."))
                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .center)
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        ForEach(preview.diffs) { diff in
                            HStack(spacing: DS.Space.s) {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(diff.localizedLabel(lang))
                                        .font(.callout.weight(.medium))
                                    Text(diff.fieldKey)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Text(diff.beforeValue)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                Image(systemName: "arrow.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                Text(diff.afterValue)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            .padding(DS.Space.s)
                            .background(
                                Color.primary.opacity(DS.Surface.fill),
                                in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                            )
                        }
                    }
                }
                .macOSScrollGutter(leading: DS.Space.xs, trailing: DS.Space.m)
                .frame(maxHeight: 240)
            }

            HStack(spacing: DS.Space.s) {
                Button(t("取消", "Cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if preview.diffs.isEmpty {
                    Button(t("应用这些更改（可 ⌘Z 撤回）", "Apply Changes (Undoable)"), action: onApply)
                        .buttonStyle(.bordered)
                        .disabled(true)
                } else {
                    Button(t("应用这些更改（可 ⌘Z 撤回）", "Apply Changes (Undoable)"), action: onApply)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(DS.Space.xl)
        .frame(width: 560)
    }
}
