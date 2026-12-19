import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Subtitle proofreading · edit diff, similar spellings, fix-everywhere loop")
@MainActor
struct SubtitleProofreadTests {
    private func cues(_ texts: [String]) -> [SubtitleCue] {
        texts.enumerated().map { i, t in
            SubtitleCue(index: "\(i + 1)", timing: String(format: "00:00:%02d,000 --> 00:00:%02d,500", i * 2, i * 2 + 1), text: t)
        }
    }

    @Test("A partial fix widens to the whole name; Latin fixes widen to whole words")
    func diffWidening() {
        #expect(SubtitleEditDiff.pair(old: "今天温凯街来开会", new: "今天温开杰来开会") == SubtitleEditPair(wrong: "温凯街", right: "温开杰"))
        #expect(SubtitleEditDiff.pair(old: "我们去看房产消融", new: "我们去看房颤消融") == SubtitleEditPair(wrong: "房产", right: "房颤"))
        #expect(SubtitleEditDiff.pair(old: "deploy to kubernetis now", new: "deploy to Kubernetes now") == SubtitleEditPair(wrong: "kubernetis", right: "Kubernetes"))
        #expect(SubtitleEditDiff.pair(old: "same", new: "same") == nil)
    }

    @Test("Finds every spelling that sounds like the fixed name, leaves the right one alone")
    func findsHomophones() {
        let doc = cues([
            "感谢温开杰的分享",
            "文凯杰说下周发布",
            "闻开届还提到了预算",
            "温凯街今天不在",
            "这里没有人名",
            "温开节也来了",
        ])
        let found = SubtitleSimilarFinder.find(SubtitleEditPair(wrong: "温凯街", right: "温开杰"), in: doc)
        let byCue = Dictionary(grouping: found, by: \.cueIndex)
        #expect(byCue[0] == nil)
        #expect(byCue[1]?.first?.original == "文凯杰")
        #expect(byCue[1]?.first?.match == .phonetic)
        #expect(byCue[2]?.first?.original == "闻开届")
        #expect(byCue[3]?.first?.match == .exact)
        #expect(byCue[4] == nil)
        // jie vs jie2/节: same syllable after tone stripping → phonetic.
        #expect(byCue[5]?.first?.original == "温开节")

        let fixed = SubtitleSimilarFinder.apply(found, to: doc)
        #expect(fixed.map(\.text) == [
            "感谢温开杰的分享", "温开杰说下周发布", "温开杰还提到了预算", "温开杰今天不在", "这里没有人名", "温开杰也来了",
        ])
    }

    @Test("Latin: one-letter slips are ticked, two-letter ones only suggested")
    func latinCandidates() {
        let doc = cues(["kubernetis cluster", "Kubernetes is fine", "kubernates and kubernetes"])
        let found = SubtitleSimilarFinder.find(SubtitleEditPair(wrong: "kubernetis", right: "Kubernetes"), in: doc)
        #expect(found.contains { $0.cueIndex == 0 && $0.match == .exact })
        #expect(!found.contains { $0.cueIndex == 1 })
        #expect(found.contains { $0.cueIndex == 2 && $0.original == "kubernates" && $0.match == .phonetic })
        #expect(found.contains { $0.cueIndex == 2 && $0.original == "kubernetes" && $0.match == .phonetic })
    }

    @Test("Timing parses SRT and VTT")
    func timing() {
        let r = SubtitleTiming.parse("00:01:02,500 --> 00:01:04,000")
        #expect(r?.start == 62.5)
        #expect(r?.end == 64)
        #expect(SubtitleTiming.parse("01:02.500 --> 01:04.000 align:start")?.start == 62.5)
        #expect(SubtitleTiming.label(3725) == "1:02:05")
    }

    @Test("Session: edit one cue → candidates → replace all → learn → undo → save mirrors")
    func sessionLoop() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("proofread-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let srt = dir.appendingPathComponent("talk.srt")
        let txt = dir.appendingPathComponent("talk.txt")
        let translated = dir.appendingPathComponent("talk_bilingual.srt")
        let original = cues(["温凯街开场", "文凯杰总结", "闻开届提问"])
        try SubtitleTermProcessor.renderSRT(cues: original).write(to: srt, atomically: true, encoding: .utf8)
        try "old".write(to: txt, atomically: true, encoding: .utf8)
        try "keep".write(to: translated, atomically: true, encoding: .utf8)

        let doc = try SubtitleEditDocument.load(fileURL: srt, outputs: [srt, txt, translated])
        #expect(doc.mirrorURLs == [txt])

        let session = SubtitleProofreadSession()
        session.open(doc)
        session.drafts[0] = "温开杰开场"
        session.commit(0)
        #expect(session.pendingPair == SubtitleEditPair(wrong: "温凯街", right: "温开杰"))
        #expect(session.candidates.count == 2)
        #expect(session.checkedCount == 2)

        var learned: [(String, String)] = []
        let replaced = session.applyChecked { learned.append(($0, $1)) }
        #expect(replaced == 2)
        #expect(session.drafts == ["温开杰开场", "温开杰总结", "温开杰提问"])
        #expect(Set(learned.map(\.0)) == ["温凯街", "文凯杰", "闻开届"])
        #expect(learned.allSatisfy { $0.1 == "温开杰" })
        #expect(session.pendingPair == nil)

        session.undo()
        #expect(session.drafts == ["温开杰开场", "文凯杰总结", "闻开届提问"])
        session.undo()
        #expect(session.drafts == ["温凯街开场", "文凯杰总结", "闻开届提问"])

        session.drafts[1] = "温开杰总结"
        session.commit(1)
        session.applyChecked()
        try session.save()
        let savedTxt = try String(contentsOf: txt, encoding: .utf8)
        #expect(savedTxt == "温开杰开场\n温开杰总结\n温开杰提问\n")
        #expect(try String(contentsOf: translated, encoding: .utf8) == "keep")
        #expect(!session.isDirty)
    }
}
