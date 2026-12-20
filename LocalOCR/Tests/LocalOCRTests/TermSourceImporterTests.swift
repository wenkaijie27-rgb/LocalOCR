import Foundation
import Testing
@testable import LocalOCRCore

struct TermSourceImporterTests {
    private func temp(_ name: String, _ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func meshDescriptorsBecomeAFolderTree() throws {
        let xml = """
        <?xml version="1.0"?>
        <DescriptorRecordSet>
        <DescriptorRecord><DescriptorUI>D1</DescriptorUI><DescriptorName><String>Cardiovascular Diseases</String></DescriptorName>
          <TreeNumberList><TreeNumber>C14</TreeNumber></TreeNumberList></DescriptorRecord>
        <DescriptorRecord><DescriptorUI>D2</DescriptorUI><DescriptorName><String>Heart Diseases</String></DescriptorName>
          <TreeNumberList><TreeNumber>C14.280</TreeNumber></TreeNumberList></DescriptorRecord>
        <DescriptorRecord><DescriptorUI>D3</DescriptorUI><DescriptorName><String>Atrial Fibrillation</String></DescriptorName>
          <TreeNumberList><TreeNumber>C14.280.067.198</TreeNumber></TreeNumberList>
          <ConceptList><Concept><TermList>
            <Term><String>Atrial Fibrillation</String></Term><Term><String>Auricular Fibrillation</String></Term>
          </TermList></Concept></ConceptList></DescriptorRecord>
        <DescriptorRecord><DescriptorUI>D4</DescriptorUI><DescriptorName><String>Humans</String></DescriptorName>
          <TreeNumberList><TreeNumber>B01.050</TreeNumber></TreeNumberList></DescriptorRecord>
        </DescriptorRecordSet>
        """
        let entries = MeSHDescriptorParser.parse(fileURL: try temp("desc.xml", xml))
        let af = try #require(entries.first { $0.term == "Atrial Fibrillation" })
        #expect(af.path == ["Diseases", "Cardiovascular Diseases", "Heart Diseases"])
        #expect(af.aliases == ["Auricular Fibrillation"])
        #expect(!entries.contains { $0.term == "Humans" })   // organisms are left out
    }

    @Test func tbxGivesOnePackPerLanguageWithTargets() throws {
        let tbx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <martif><text><body>
        <termEntry id="1"><descrip type="subjectField">FINANCE</descrip>
          <langSet xml:lang="en"><tig><term>interest rate</term></tig></langSet>
          <langSet xml:lang="fr"><tig><term>taux d'intérêt</term></tig></langSet>
          <langSet xml:lang="de"><tig><term>Zinssatz</term></tig></langSet>
        </termEntry>
        </body></text></martif>
        """
        let packs = TBXParser.parse(fileURL: try temp("iate.tbx", tbx), languages: ["en", "fr"])
        #expect(Set(packs.keys) == ["en", "fr"])
        let en = try #require(packs["en"]?.first)
        #expect(en.term == "interest rate")
        #expect(en.path == ["FINANCE"])
        #expect(en.targets?["de"] == "Zinssatz")
    }

    @Test func sogouCellDictionaryIsRead() throws {
        var bytes = [UInt8](repeating: 0, count: 0x2628)
        bytes[0] = 0x40; bytes[1] = 0x15
        func u16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
        func utf16(_ s: String) -> [UInt8] { s.utf16.flatMap { u16(Int($0)) } }
        let word = utf16("房颤")
        bytes += u16(1) + u16(4) + u16(0) + u16(1)          // one word, two pinyin indices
        bytes += u16(word.count) + word + u16(10) + u16(37) + [UInt8](repeating: 0, count: 8)
        let parsed = try #require(SogouCellParser.parse(Data(bytes)))
        #expect(parsed.entries.map(\.term) == ["房颤"])
        #expect(parsed.entries.first?.weight == 37)
    }

    @Test func githubRepoAddressesAreUnderstood() {
        #expect(GitHubRepoScanner.parseRepo("github.com/iDvel/rime-ice")?.repo == "rime-ice")
        let ref = GitHubRepoScanner.parseRepo("https://github.com/thunlp/THUOCL/tree/master/data")
        #expect(ref?.owner == "thunlp")
        #expect(ref?.branch == "master")
        #expect(GitHubRepoScanner.parseRepo("https://example.com/a/b") == nil)
    }

    @Test func curatedCatalogItemsDecodeFoldersAndLanguages() throws {
        let json = """
        {"version":3,"updated":"2026-12-20","sources":[{"id":"lx-medicine-zh","nameZH":"医学 · 中文","nameEN":"Medicine · Chinese",
        "category":"medical","downloadURL":"https://example.com/zh.json","format":"json","language":"zh","kind":"tree",
        "provider":"LocalOCR-Lexicons","domain":"medicine","folders":[{"path":"疾病 › 心血管疾病","count":86}]}]}
        """
        let item = try #require(TermPackCatalog.decode(Data(json.utf8))?.items.first)
        #expect(item.isTree && item.isCurated)
        #expect(item.domain == "medicine")
        #expect(item.folders.first?.count == 86)
        let langs = TermPackCatalog.preferredLanguages(appLanguage: .zhHans, subtitle: "ja", translationTarget: "zh-Hans")
        #expect(langs == ["zh", "en", "ja"])
    }
}
