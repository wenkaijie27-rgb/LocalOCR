import LocalOCRCore
import SwiftUI

// The introduction is where longer explanations belong, so its body text may run past one line.

/// Introduction to the lexicon page, three steps. Opens once by itself; 「再看一遍介绍」 reopens it.
struct LexiconGuideView: View {
    let lang: AppLanguage
    @Binding var step: Int
    let onClose: () -> Void

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private struct Page {
        let color: Color
        let icon: String
        let title: String
        let body: String
        let example: String
    }

    private var pages: [Page] {
        [
            Page(
                color: LexiconPalette.slate, icon: "text.badge.star",
                title: t("这次用的词", "This job's terms"),
                body: t("这次会议、视频或文档里特有的人名、产品名和缩写。它们最先放进模型的提示里，模型听到或看到时更容易写对。", // ui-lint: allow introduction body text
                        "Names, products and abbreviations specific to this meeting, video or document. They go into the model's prompt first, so it is more likely to get them right."),
                example: t("例：小温、温开杰、LocalOCR、PPI", "e.g. Dana, LocalOCR, PPI")
            ),
            Page(
                color: LexiconPalette.ochre, icon: "books.vertical",
                title: t("常用领域词", "Domain terms"),
                body: t("从「词库源」装一个领域词库，再只勾你需要的文件夹。每个模型的提示只放得下几十到几百个词，App 会挑和当前内容最相关的放进去。", // ui-lint: allow introduction body text
                        "Install a domain lexicon from Sources and check only the folders you need. Each model's prompt holds a few dozen to a few hundred terms; the app picks the most relevant ones."),
                example: t("例：医学 › 疾病 › 心血管疾病", "e.g. Medicine › Diseases › Cardiovascular")
            ),
            Page(
                color: LexiconPalette.lavender, icon: "wand.and.stars",
                title: t("自动纠错", "Automatic correction"),
                body: t("放不进提示的词不会浪费：识别完以后，读音或字形相近的错写会被改成词库里的写法。你在字幕校对里改过的错，也会记下来，以后自动改对。", // ui-lint: allow introduction body text
                        "Terms that don't fit in the prompt still help: after recognition, look-alike and sound-alike mistakes are changed to the lexicon's spelling. Corrections you make while proofreading are remembered."),
                example: t("例：温凯街 → 温开杰", "e.g. Kubernets → Kubernetes")
            ),
        ]
    }

    var body: some View {
        let page = pages[min(max(0, step), pages.count - 1)]
        VStack(alignment: .leading, spacing: 16) {
            Text(t("领域词库怎么用", "How the lexicon works"))
                .font(.title3.weight(.semibold))
            diagram(active: step)
            VStack(alignment: .leading, spacing: 8) {
                Label(page.title, systemImage: page.icon)
                    .font(.headline)
                    .foregroundStyle(page.color)
                Text(page.body)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Text(page.example)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 120, alignment: .top)
            HStack {
                HStack(spacing: 8) {
                    ForEach(0..<pages.count, id: \.self) { index in
                        Circle()
                            .fill(index == step ? Color.primary.opacity(0.7) : Color.primary.opacity(0.18))
                            .frame(width: 6, height: 6)
                    }
                }
                Spacer()
                Button(t("跳过", "Skip")) { onClose() }
                    .keyboardShortcut(.cancelAction)
                if step > 0 {
                    Button(t("上一步", "Back")) { step -= 1 }
                }
                Button(step == pages.count - 1 ? t("开始使用", "Done") : t("下一步", "Next")) {
                    if step == pages.count - 1 { onClose() } else { step += 1 }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    /// The three things feeding one model: terms in the prompt, then correction after it.
    private func diagram(active: Int) -> some View {
        let boxes = pages
        return HStack(spacing: 12) {
            VStack(spacing: 8) {
                ForEach(0..<2, id: \.self) { index in
                    box(boxes[index].title, color: boxes[index].color, active: active == index)
                }
            }
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            box(t("模型提示\n（名额有限）", "Model prompt\n(limited room)"), color: .secondary, active: false)
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            box(t("识别结果", "Result"), color: .secondary, active: false)
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            box(boxes[2].title, color: boxes[2].color, active: active == 2)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func box(_ text: String, color: Color, active: Bool) -> some View {
        Text(text)
            .font(.caption.weight(active ? .semibold : .regular))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(minWidth: 76)
            .background(color.opacity(active ? 0.28 : 0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(color.opacity(active ? 0.8 : 0), lineWidth: 1))
    }
}
