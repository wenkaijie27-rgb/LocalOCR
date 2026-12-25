import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Phase 5 · Meeting Minutes Markdown Export & Subtitle Re-translation")
struct Phase5MinutesAndRetranslateTests {
    @Test("MeetingMinutesExporter groups consecutive speaker turns and preserves timestamps")
    func groupTurnsMergesConsecutiveSpeakers() {
        let cues = [
            SubtitleCue(index: "1", timing: "00:00:01,000 --> 00:00:04,000", text: "说话人 1：大家好，今天讨论 v2.0.0 发布。"),
            SubtitleCue(index: "2", timing: "00:00:04,500 --> 00:00:08,000", text: "先核对双架构打包流程。"),
            SubtitleCue(index: "3", timing: "00:00:09,000 --> 00:00:12,000", text: "说话人 2：Intel Lite 版本已经验证通过。"),
            SubtitleCue(index: "4", timing: "00:00:13,000 --> 00:00:16,000", text: "说话人 1：好的，准备打 tag。"),
        ]
        // Cue 2 has no explicit speaker prefix, so it stays as its own unattributed turn when speakers differ.
        let turns = MeetingMinutesExporter.groupTurns(
            cues: cues,
            knownSpeakers: ["说话人 1", "说话人 2"],
            mergeConsecutive: true
        )
        #expect(turns.count == 4)
        #expect(turns[0].speaker == "说话人 1")
        #expect(turns[0].startLabel == "00:01")
        #expect(turns[2].speaker == "说话人 2")

        // Consecutive same-speaker cues merge cleanly into one turn
        let consecutive = [
            SubtitleCue(index: "1", timing: "00:00:01,000 --> 00:00:03,000", text: "Alice: First line."),
            SubtitleCue(index: "2", timing: "00:00:03,500 --> 00:00:06,000", text: "Alice: Second line."),
            SubtitleCue(index: "3", timing: "00:00:07,000 --> 00:00:09,000", text: "Bob: Agreed."),
        ]
        let merged = MeetingMinutesExporter.groupTurns(
            cues: consecutive,
            knownSpeakers: ["Alice", "Bob"],
            mergeConsecutive: true
        )
        #expect(merged.count == 2)
        #expect(merged[0].speaker == "Alice")
        #expect(merged[0].lines == ["First line.", "Second line."])
        #expect(merged[0].startLabel == "00:01")
        #expect(merged[0].endLabel == "00:06")
        #expect(merged[1].speaker == "Bob")
    }

    @Test("MeetingMinutesExporter renders structured bilingual Markdown with optional AI summary")
    func renderMarkdownTemplates() {
        let cues = [
            SubtitleCue(index: "1", timing: "00:00:05,000 --> 00:00:10,000", text: "张三：确认下周上线。"),
            SubtitleCue(index: "2", timing: "00:00:11,000 --> 00:00:15,000", text: "李四：我来更新文档。"),
        ]
        let mdPlaceholder = MeetingMinutesExporter.renderMarkdown(
            cues: cues,
            knownSpeakers: ["张三", "李四"],
            options: MeetingMinutesOptions(title: "周会记录", durationText: "10:00", language: .zhHans)
        )
        #expect(mdPlaceholder.contains("# 周会记录"))
        #expect(mdPlaceholder.contains("参会说话人"))
        #expect(mdPlaceholder.contains("### 待办事项"))
        #expect(mdPlaceholder.contains("- [ ] "))
        #expect(mdPlaceholder.contains("### 张三 · `00:05 – 00:10`"))

        let mdWithAI = MeetingMinutesExporter.renderMarkdown(
            cues: cues,
            knownSpeakers: ["张三", "李四"],
            options: MeetingMinutesOptions(
                title: "Weekly Sync",
                language: .en,
                aiSummaryMarkdown: "### Key Topics\n- Ship v2.0.0"
            )
        )
        #expect(mdWithAI.contains("## Summary & Action Items"))
        #expect(mdWithAI.contains("- Ship v2.0.0"))
        #expect(mdWithAI.contains("## Transcript by Speaker"))
    }

    @Test("SubtitleManager.resolveRetranslateMode respects explicit override and falls back from none to bilingual")
    func resolveRetranslateModes() {
        #expect(SubtitleManager.resolveRetranslateMode(requested: nil, configured: SubtitleTranslateMode.none) == .bilingual)
        #expect(SubtitleManager.resolveRetranslateMode(requested: nil, configured: .translatedOnly) == .translatedOnly)
        #expect(SubtitleManager.resolveRetranslateMode(requested: .bilingual, configured: .translatedOnly) == .bilingual)
        #expect(SubtitleManager.resolveRetranslateMode(requested: SubtitleTranslateMode.none, configured: SubtitleTranslateMode.none) == .bilingual)
    }
}
