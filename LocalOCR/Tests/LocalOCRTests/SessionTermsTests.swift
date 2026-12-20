import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Session terms input")
struct SessionTermsTests {
    @Test func splitsOnAnyCommonSeparator() {
        let terms = SessionTermsCodec.canonicalTerms("小温/温开杰、小李，李洪杨;宋俊鹏\nLocalOCR, Apple Intelligence｜房颤")
        #expect(terms == ["小温", "温开杰", "小李", "李洪杨", "宋俊鹏", "LocalOCR", "Apple Intelligence", "房颤"])
    }

    @Test func spaceSplitsOnlyNextToCJK() {
        #expect(SessionTermsCodec.canonicalTerms("小温 温开杰 LocalOCR 产品") == ["小温", "温开杰", "LocalOCR", "产品"])
        #expect(SessionTermsCodec.canonicalTerms("Apple Intelligence") == ["Apple Intelligence"])
        #expect(SessionTermsCodec.canonicalTerms("iPhone 16 Pro") == ["iPhone 16 Pro"])
    }

    @Test func correctionArrowsInAnyWidth() {
        for arrow in ["=>", "＝＞", "->", "→", "="] {
            let items = SessionTermsCodec.parse("温凯街\(arrow)温开杰")
            #expect(items == [.correction(wrong: "温凯街", right: "温开杰")], "arrow \(arrow)")
        }
        // Only the word right before the arrow is the wrong spelling; the rest are plain terms.
        let mixed = SessionTermsCodec.parse("小温/温开杰/温凯街=>温开杰, LocalOCR")
        #expect(mixed == [
            .term("小温"),
            .term("温开杰"),
            .correction(wrong: "温凯街", right: "温开杰"),
            .term("LocalOCR"),
        ])
    }

    @Test func literalExampleFromOldHelpIsIgnored() {
        let items = SessionTermsCodec.parse("小温/温开杰/小李/李洪杨/小宋/宋俊鹏/错=>对")
        #expect(items == ["小温", "温开杰", "小李", "李洪杨", "小宋", "宋俊鹏"].map { SessionTermItem.term($0) })
    }

    @Test func serializeRoundTripsAndRulesGroupAliases() {
        let raw = "小温、温凯街=>温开杰\n文凯杰=>温开杰"
        let items = SessionTermsCodec.parse(raw)
        #expect(SessionTermsCodec.parse(SessionTermsCodec.serialize(items)) == items)
        let rules = SubtitleTermProcessor.parseCustomHotwords(raw)
        #expect(rules.map(\.canonical) == ["小温", "温开杰"])
        #expect(rules.last?.aliases == ["温凯街", "文凯杰"])
    }

    @MainActor @Test func budgetReportsTermsThatDoNotFit() {
        let many = (1...60).map { "测试专有名词\($0)" }
        let lines = SessionBudget.lines(
            terms: many,
            specs: [("whisper", "Whisper", .whisper(modelID: "x"))],
            lexiconStore: nil
        )
        let line = try! #require(lines.first)
        #expect(line.sessionUsed <= line.spec.capacity)
        #expect(!line.dropped.isEmpty)
        // Earlier chips win: whatever does not fit is the tail of the list.
        #expect(line.dropped == Array(many.suffix(line.dropped.count)))
    }
}
