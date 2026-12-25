import SwiftUI

public struct SettingsResetChoiceSheet: View {
    public let currentScopeTitle: String
    public let currentScopeDetail: String?
    public let showCurrentScopeOption: Bool
    public let lang: AppLanguage
    public let onResetCurrentScope: () -> Void
    public let onResetAll: () -> Void
    public let onCancel: () -> Void

    public init(
        currentScopeTitle: String,
        currentScopeDetail: String? = nil,
        showCurrentScopeOption: Bool = true,
        lang: AppLanguage,
        onResetCurrentScope: @escaping () -> Void,
        onResetAll: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.currentScopeTitle = currentScopeTitle
        self.currentScopeDetail = currentScopeDetail
        self.showCurrentScopeOption = showCurrentScopeOption
        self.lang = lang
        self.onResetCurrentScope = onResetCurrentScope
        self.onResetAll = onResetAll
        self.onCancel = onCancel
    }

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    public var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            HStack(spacing: DS.Space.m) {
                Image(systemName: "arrow.counterclockwise.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(t("恢复默认设置", "Reset to Defaults"))
                        .font(.headline)
                    Text(t("恢复后仍可按 ⌘Z 撤回本次操作", "You can still undo this reset with ⌘Z"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: DS.Space.s) {
                Label(
                    t("已下载的模型、词库、场景预设与钥匙串 API Key 不会被删除。", "Downloaded models, lexicons, scene presets, and Keychain API keys are kept."),
                    systemImage: "checkmark.shield.fill"
                )
                .font(.callout)
                .foregroundStyle(.secondary)

                if let currentScopeDetail, showCurrentScopeOption {
                    Text(currentScopeDetail)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.primary.opacity(DS.Surface.fill),
                in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                    .strokeBorder(Color.primary.opacity(DS.Surface.stroke), lineWidth: 1)
            }

            HStack(spacing: DS.Space.s) {
                Button(t("取消", "Cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Spacer()

                if showCurrentScopeOption {
                    Button(t("仅恢复「\(currentScopeTitle)」默认", "Reset “\(currentScopeTitle)” Only"), action: onResetCurrentScope)
                        .buttonStyle(.borderedProminent)
                }

                Button(t("恢复全部设置默认", "Reset All Settings"), role: .destructive, action: onResetAll)
                    .buttonStyle(.bordered)
                    .tint(.red)
            }
        }
        .padding(DS.Space.xl)
        .frame(width: 480)
    }
}
