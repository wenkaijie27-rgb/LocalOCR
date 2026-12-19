import Foundation
import Testing
@testable import LocalOCRCore

/// Library files, undoable deletion, termness, budget layers, term sources and the proofreading fixes.
@Suite("User library, layers and proofreading fixes")
struct UserLibraryAndLayersTests {
    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("localocr_lib_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor
    @Test("Own tables are one file each; renaming renames the file; deleting goes to the Trash and undo brings it back")
    func glossaryFilesAndUndo() throws {
        let tmp = try tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let dir = tmp.appendingPathComponent("My Lexicons", isDirectory: true)
        let store = GlossaryStore(directoryURL: dir, legacyStoreURL: tmp.appendingPathComponent("none.json"))
        let profile = store.addProfile(name: "医学")
        store.addEntry(profileID: profile.id, source: "房颤", target: "atrial fibrillation")
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("医学.json").path))

        store.renameProfile(profile.id, to: "心内科")
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("心内科.json").path))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("医学.json").path))

        let deletion = store.deleteProfile(id: profile.id, message: "deleted")
        #expect(store.profiles.isEmpty)
        #expect(deletion != nil)
        #expect(deletion?.undo() == true)
        #expect(store.profiles.first?.entries.first?.source == "房颤")
    }

    @MainActor
    @Test("Legacy glossaries.json migrates without empty seed tables and junk sentences")
    func legacyGlossaryMigration() throws {
        let tmp = try tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let legacy = tmp.appendingPathComponent("glossaries.json")
        let json = """
        {"profiles":[{"id":"\(UUID().uuidString)","name":"默认专业术语 (terms.txt)","entries":[
          {"id":"\(UUID().uuidString)","source":"以下是关于医学的术语：房颤、心衰","target":""},
          {"id":"\(UUID().uuidString)","source":"Kubernetes","target":""}]},
         {"id":"\(UUID().uuidString)","name":"漫画角色与专有名词","entries":[]}]}
        """
        try json.write(to: legacy, atomically: true, encoding: .utf8)
        let store = GlossaryStore(directoryURL: tmp.appendingPathComponent("My Lexicons", isDirectory: true), legacyStoreURL: legacy)
        #expect(store.profiles.count == 1)
        let names = store.profiles.first?.entries.map(\.source) ?? []
        #expect(names.contains("房颤"))
        #expect(names.contains("Kubernetes"))
        #expect(!names.contains { $0.contains("以下是") })
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
    }

    @Test("Termness keeps everyday words out and specialist words in")
    func termness() {
        #expect(LexiconTermness.isAvailable)
        #expect(LexiconTermness.score("医院") < LexiconTermness.defaultThreshold)
        #expect(LexiconTermness.score("检查") < LexiconTermness.defaultThreshold)
        #expect(LexiconTermness.score("房室传导阻滞") == 1)
        #expect(LexiconTermness.score("Kubernetes") == 1)
    }

    @Test("Session terms take at most their share first; leftover room returns to them")
    func sessionShareAllocation() {
        let selected = (0..<40).map { LexiconEntry(id: "p#t\($0)", term: "术语\($0)", path: ["p"], weight: 0.5, freq: 100) }
        let session = (0..<40).map { "人名\($0)" }
        let spec = TermInjectionSpec.appleVision
        let alloc = LexiconAllocator.allocate(spec: spec, selected: selected, sessionTerms: session, sessionShare: 0.4)
        let usage = alloc.usageByTier
        #expect((usage[.session] ?? 0) == 40)          // all fit once the others are placed
        #expect((usage[.scored] ?? 0) == 40)
        #expect(alloc.frontTiers.first == .session)    // session terms still come first

        let tight = TermInjectionSpec(modelID: "t", displayName: "t", channel: .visionCustomWords, unit: .entries, capacity: 20)
        let squeezed = LexiconAllocator.allocate(spec: tight, selected: selected, sessionTerms: session, sessionShare: 0.4)
        #expect((squeezed.usageByTier[.session] ?? 0) == 8)   // 40 % of 20
        #expect((squeezed.usageByTier[.scored] ?? 0) == 12)
    }

    @Test("Term sources: GitHub blob links become raw links; rime dictionaries and line lists parse")
    func termSources() {
        #expect(TermPackCatalog.rawURL(from: "https://github.com/a/b/blob/main/x/y.txt")?.absoluteString == "https://raw.githubusercontent.com/a/b/main/x/y.txt")
        #expect(TermPackSourceFormat.guess(fileName: "clinic.dict.yaml") == .rimeDict)
        let rime = """
        # comment
        ---
        name: clinic
        ...
        房室传导阻滞\tfang shi\t100
        心房颤动\txin fang\t50
        """
        #expect(TermPackParser.parse(raw: rime, formatHint: .rimeDict).map(\.term) == ["房室传导阻滞", "心房颤动"])
        #expect(TermPackParser.parse(raw: "甲状腺\n\n肾小球\n", formatHint: .lineList).map(\.term) == ["甲状腺", "肾小球"])
        #expect(TermPackCatalog.builtIn.count >= 20)
    }

    @Test("Re-recognition audio joins clips with silence and keeps their positions")
    func joinClips() {
        let clip = Data(count: 32_000)   // 1 s of 16 kHz mono 16-bit
        let joined = SubtitleManager.joinClips([clip, clip], gapSeconds: 1.5)
        #expect(joined.spans.count == 2)
        #expect(abs(joined.spans[0].start - 0) < 0.001)
        #expect(abs(joined.spans[1].start - 2.5) < 0.001)
        #expect(SubtitleManager.simplifiedChinese("最後們說") == "最后们说")
    }

    @MainActor
    @Test("Proofreading: undo back to the saved text is not dirty; re-recognition becomes suggestions")
    func proofreadSession() async throws {
        let tmp = try tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let srt = tmp.appendingPathComponent("a.srt")
        try "1\n00:00:01,000 --> 00:00:02,000\n我是文凯杰\n\n2\n00:00:03,000 --> 00:00:04,000\n闻开届来了\n".write(to: srt, atomically: true, encoding: .utf8)
        let media = tmp.appendingPathComponent("a.wav")
        try Data().write(to: media)

        let session = SubtitleProofreadSession()
        session.open(try SubtitleEditDocument.load(fileURL: srt, mediaURL: media))
        #expect(!session.isDirty)
        session.drafts[0] = "我是温开杰"
        session.commit(0)
        #expect(session.isDirty)
        session.undo()
        #expect(!session.isDirty)

        session.drafts[0] = "我是温开杰"
        session.commit(0)
        #expect(!session.candidates.isEmpty)
        await session.retranscribeChecked { _, ranges, _ in ranges.map { _ in "温开杰来了" } }
        #expect(session.document?.cues[1].text == "闻开届来了")   // not overwritten
        #expect(session.suggestions.first?.proposed == "温开杰来了")
        session.acceptAllSuggestions()
        #expect(session.document?.cues[1].text == "温开杰来了")
        #expect(session.suggestions.isEmpty)
    }
}

@Suite("Term source manifest")
struct TermSourceManifestTests {
    @MainActor
    @Test("Installed sources survive a relaunch")
    func manifestRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("localocr_packs_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = TermPackManager(directoryURL: dir)
        let pack = try first.importFromPastedText("房颤, 心衰", customName: "心内科")
        let second = TermPackManager(directoryURL: dir)
        #expect(second.installedPacks.map(\.id) == [pack.id])
    }
}
