import SwiftUI

/// Shown where the translation would be when it failed. Retry is the button below it.
public struct TranslationErrorNote: View {
    let message: String
    let lang: AppLanguage

    public init(message: String, lang: AppLanguage) {
        self.message = message
        self.lang = lang
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Label(L10n.t("翻译失败", "Translation failed", lang), systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
