import SwiftUI

/// "区分说话人" switch for the meeting recorder and the subtitle page: off by default; with an optional number of
/// people and a hint when the model is missing.
public struct SpeakerLabelsControl: View {
    @Bindable var settings: AppSettings
    let disabled: Bool
    let onOpenModels: (() -> Void)?

    public init(settings: AppSettings, disabled: Bool = false, onOpenModels: (() -> Void)? = nil) {
        self.settings = settings
        self.disabled = disabled
        self.onOpenModels = onOpenModels
    }

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    /// Why labels cannot be added right now, or nil when the model is there.
    private var missingReason: String? {
        let id = settings.selectedModelID(for: .speakers)
        if id.isEmpty { return t("模型页里设成了不使用", "turned off on the Models page") }
        if ModelLocator.locate(id: id, role: .speakers, settings: settings) == nil { return t("还没有下载模型（约 22 MB）", "model not downloaded (about 22 MB)") }
        return nil
    }

    public var body: some View {
        HStack(spacing: DS.Space.s) {
            Toggle(t("区分说话人", "Label speakers"), isOn: $settings.subtitleSpeakerLabels)
                .toggleStyle(.checkbox)
                .font(.caption)
                .disabled(disabled)
            InfoButton(t(
                "在每句字幕前标上「说话人 1：」「说话人 2：」。不用先告诉它几个人；知道人数可以在右边选，只作参考。分错了可以在字幕校对里改名或合并。全部在本机完成。",
                "Puts \"Speaker 1:\" and \"Speaker 2:\" in front of each line. You don't need to say how many people there are; if you know, pick it on the right as a hint. Rename or merge speakers in Proofreading. Runs on this Mac."
            ))
            if settings.subtitleSpeakerLabels {
                Picker(t("人数", "People"), selection: $settings.subtitleSpeakerCount) {
                    Text(t("人数不限", "Any number")).tag(0)
                    ForEach(2...12, id: \.self) { n in
                        Text(t("约 \(n) 人", "About \(n)")).tag(n)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .disabled(disabled)
                .help(t("知道大概几个人时选上，只作参考", "Roughly how many people speak; only a hint"))
                if let reason = missingReason {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                    if let onOpenModels {
                        Button(t("去下载…", "Download…"), action: onOpenModels)
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}
