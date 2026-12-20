import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Subtitle tidy")
struct SubtitleTidyTests {
    @Test func chinesePunctuation() {
        #expect(SubtitleTidy.normalizeChinesePunctuation(",好。") == "好。")
        #expect(SubtitleTidy.normalizeChinesePunctuation("好的,老师,然后呢?") == "好的，老师，然后呢？")
        #expect(SubtitleTidy.normalizeChinesePunctuation("就有0.275,0.270") == "就有0.275，0.270")
        #expect(SubtitleTidy.normalizeChinesePunctuation("一共1,000只") == "一共1,000只")
        #expect(SubtitleTidy.normalizeChinesePunctuation("他说 Hello, world 然后") == "他说 Hello, world 然后")
        #expect(SubtitleTidy.normalizeChinesePunctuation("好, OK") == "好，OK")
        #expect(SubtitleTidy.normalizeChinesePunctuation("然后切一点做WB,") == "然后切一点做WB，")
        #expect(SubtitleTidy.normalizeChinesePunctuation("换这个A16,A16是") == "换这个A16，A16是")
    }

    @Test func longCueIsSplitWithTimeSharedOut() {
        let srt = """
        1
        00:00:05,500 --> 00:00:39,680
        好的好的，老师，然后我这次的就是细胞，然后细胞传到小皿之后，感觉它状态不是很好，然后我就传代了一下。然后后面三张是大皿的情况，之前养的时候细胞的状态。

        2
        00:00:40,000 --> 00:00:41,000
        好。

        """
        let out = SubtitleTidy.tidySRT(srt, chinese: true)
        let cues = TranslationService.parseSubtitleCues(out, fileExtension: "srt")
        #expect(cues.count > 3)
        #expect(cues.first?.timing.hasPrefix("00:00:05,500") == true)
        #expect(cues.dropLast().last?.timing.hasSuffix("00:00:39,680") == true)
        #expect(cues.last?.text == "好。")
        #expect(cues.dropLast().map(\.text).joined() == "好的好的，老师，然后我这次的就是细胞，然后细胞传到小皿之后，感觉它状态不是很好，然后我就传代了一下。然后后面三张是大皿的情况，之前养的时候细胞的状态。")
        for cue in cues {
            #expect(cue.text.count <= SubtitleTidy.maxChars(chinese: true))
            let (s, e) = SubtitleTidy.parseTiming(cue.timing)!
            #expect(e >= s)
        }
        #expect(out.hasPrefix("1\n"))
    }

    @Test func shortCuesAndEnglishLeftAlone() {
        let srt = "1\n00:00:00,000 --> 00:00:02,000\nHello, world.\n"
        #expect(SubtitleTidy.tidySRT(srt) == srt)
    }

    @Test func emptyCuesDropped() {
        let srt = "1\n00:00:00,000 --> 00:00:01,000\n,\n\n2\n00:00:01,000 --> 00:00:02,000\n对。\n"
        let cues = TranslationService.parseSubtitleCues(SubtitleTidy.tidySRT(srt, chinese: true), fileExtension: "srt")
        #expect(cues.map(\.text) == ["对。"])
    }
}
