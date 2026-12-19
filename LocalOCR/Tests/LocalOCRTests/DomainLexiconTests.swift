import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Domain Lexicon 2.0 · tree, budgets, matcher, gated correction")
struct DomainLexiconTests {
    private func entry(_ term: String, _ path: [String], variants: [String] = [], targets: [String: String] = [:], freq: Int = 0, dnt: Bool = false) -> LexiconEntry {
        LexiconEntry(id: "\(LexiconSelection.nodeKey(path))#\(term)", term: term, variants: variants, targets: targets, path: path, freq: freq, doNotTranslate: dnt)
    }

    @Test("Tri-state selection: subtree rules, per-entry exclusion, pinning")
    func selectionTriState() {
        let ep = ["cat:medical", "pack:med", "内科学", "心血管", "电生理"]
        let hf = ["cat:medical", "pack:med", "内科学", "心血管", "心衰"]
        let entries = [entry("房颤消融", ep), entry("射频消融", ep), entry("希氏束起搏", ep), entry("心衰", hf)]
        let tree = LexiconTree(entries: entries)
        var sel = LexiconSelection()

        let cardio = LexiconSelection.nodeKey(Array(ep.prefix(4)))
        #expect(tree.state(of: cardio, selection: sel) == .none)

        sel.setNode(Array(ep.prefix(4)), selected: true)
        #expect(tree.state(of: cardio, selection: sel) == .all)
        #expect(tree.counts(of: cardio, selection: sel) == (4, 4))

        sel.setEntry(entries[2], selected: false)
        #expect(tree.state(of: cardio, selection: sel) == .partial)
        #expect(tree.state(of: LexiconSelection.nodeKey(hf), selection: sel) == .all)
        #expect(tree.counts(of: "cat:medical", selection: sel) == (3, 4))

        // Re-selecting a parent clears rules below it.
        sel.setNode(["cat:medical"], selected: true)
        #expect(tree.state(of: "cat:medical", selection: sel) == .all)

        sel.togglePin(entries[0])
        #expect(sel.pinned.contains(entries[0].id))
        sel.setEntry(entries[0], selected: false)
        #expect(!sel.pinned.contains(entries[0].id))
        #expect(tree.children(of: nil).map(\.id) == ["cat:medical"])
    }

    @Test("Aho-Corasick matcher: leftmost-longest, ASCII word boundaries, variants")
    func matcherHits() {
        let path = ["user", "glossary:x"]
        let entries = [
            entry("Kubernetes", path, variants: ["K8s"]),
            entry("消融", path),
            entry("房颤消融", path),
            entry("AI", path),
        ]
        let matcher = LexiconMatcher(entries: entries)
        let found = matcher.matchedEntries(in: "kubernetes 与 k8s 集群；房颤消融术后 MAIL 与 AI").map(\.term)
        #expect(found == ["Kubernetes", "房颤消融", "AI"])
        #expect(matcher.hits(in: "房颤消融").count == 1)
        #expect(matcher.hits(in: "RAIN").isEmpty)
    }

    @Test("Allocator: session → pinned → context hits → score, within Whisper token budget")
    func allocatorBudget() {
        let path = ["cat:techAI", "pack:it"]
        var entries = (1...400).map { entry("术语条目\($0)号", path, freq: 400 - $0) }
        entries.append(entry("冷门词", path, freq: 0))
        let pinnedEntry = entry("被钉住的词", path, freq: 0)
        entries.append(pinnedEntry)
        let alloc = LexiconAllocator.allocate(
            spec: .whisper(modelID: "ggml-large-v3-turbo.bin"),
            selected: entries,
            sessionTerms: ["温凯杰"],
            pinned: [pinnedEntry.id],
            contextHitIDs: [entries[399].id]
        )
        #expect(alloc.frontTerms.first == "温凯杰")
        #expect(alloc.frontTerms[1] == "被钉住的词")
        #expect(alloc.frontTerms[2] == entries[399].term)
        #expect(alloc.used <= 180)
        #expect(alloc.frontEntries.count + alloc.rearEntries.count == entries.count)
        #expect(alloc.rearEntries.contains { $0.term == "冷门词" })

        let none = LexiconAllocator.allocate(spec: .vlm(modelID: "mlx-community/PaddleOCR-VL-1.5-8bit"), selected: entries)
        #expect(none.frontTerms.isEmpty)
        #expect(none.rearEntries.count == entries.count)
        #expect(TermInjectionSpec.vlm(modelID: "mlx-community/Qwen2.5-VL-7B-Instruct-4bit").channel == .vlmPromptHint)
        #expect(TermInjectionSpec.translation(engineKey: "mlx", modelID: "mlx-community/Hy-MT1.5-1.8B-4bit").channel == .mtTermTemplate)
    }

    @Test("Glyph corrector: confusion pairs replace, ambiguous/short only flagged, real words untouched")
    func glyphCorrection() {
        let path = ["user", "glossary:x"]
        let corrector = LexiconGlyphCorrector(entries: [
            entry("Kubernetes", path),
            entry("LocalOCR", path),
            entry("房颤消融术", path),
            entry("Transformer", path),
        ])
        let r = corrector.correct("Deploy on Kubemetes with L0calOCR; 房颤消融木 is fine. Tranformer!")
        #expect(r.text.contains("Kubernetes"))
        #expect(r.text.contains("LocalOCR"))
        #expect(r.text.contains("房颤消融木"))            // 术/木 not in the confusion table → untouched
        #expect(r.text.contains("Tranformer"))            // edit distance 1 → flagged, not replaced
        #expect(r.suspects.contains { $0.replacement == "Transformer" })
        #expect(corrector.correct("Kubernetes is fine").applied.isEmpty)

        let learned = LexiconGlyphCorrector(entries: [entry("温凯杰", path)], learnedVariants: ["温凯杰": ["温开杰"]])
        #expect(learned.correct("我是温开杰").text == "我是温凯杰")
    }

    @Test("Dual-engine reconciliation promotes terms the reference engine read exactly")
    func reconcileWithVision() {
        let path = ["user", "glossary:x"]
        let corrector = LexiconGlyphCorrector(entries: [entry("Transformer", path)])
        let r = corrector.reconcile(primary: "The Tranformer layer", reference: "The Transformer layer")
        #expect(r.text == "The Transformer layer")
        #expect(corrector.reconcile(primary: "The Tranformer layer", reference: "nothing here").text == "The Tranformer layer")
    }

    @Test("Translation compliance: per-segment prompt lines, missing terms, pre-substitution")
    func translationCompliance() {
        let path = ["user", "glossary:x"]
        let matcher = LexiconMatcher(entries: [
            entry("先輩", path, targets: ["*": "学长"]),
            entry("LocalOCR", path, dnt: true),
            entry("無関係", path, targets: ["*": "无关"]),
        ])
        let src = "先輩、LocalOCRを使って！"
        let lines = LexiconCompliance.promptLines(for: matcher.matchedEntries(in: src), targetLang: "zh-Hans")
        #expect(lines.count == 2)
        #expect(!lines.joined().contains("无关"))
        let missing = LexiconCompliance.missingTerms(source: src, translation: "前辈，用 LocalOCR 吧！", matcher: matcher, targetLang: "zh-Hans")
        #expect(missing.map(\.term) == ["先輩"])
        #expect(LexiconCompliance.presubstitute(src, matcher: matcher, targetLang: "zh-Hans") == "学长、LocalOCRを使って！")
    }

    @MainActor
    @Test("LexiconStore unifies packs + own glossaries, persists selection and learns corrections")
    func storeUnifiesAndLearns() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lexicon_test_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let packs = TermPackManager(directoryURL: tmp.appendingPathComponent("packs", isDirectory: true))
        let glossary = GlossaryStore(directoryURL: tmp.appendingPathComponent("My Lexicons", isDirectory: true), legacyStoreURL: tmp.appendingPathComponent("glossaries.json"))
        let stateURL = tmp.appendingPathComponent("lexicon_state.json")
        let store = LexiconStore(termPackManager: packs, glossaryStore: glossary, stateURL: stateURL)

        let pack = try packs.importFromPastedText("温开杰=>温凯杰\nKubernetes, 房颤消融", customName: "测试包")
        #expect(store.isPackSelected(pack.id))  // auto-selected on install

        let profile = glossary.addProfile(name: "漫画")
        glossary.addEntry(profileID: profile.id, source: "先輩", target: "学长")
        store.setGlossary(profile.id, selected: true)

        let payload = store.translationGlossaryPayload()
        #expect(payload.contains("学长"))
        #expect(!payload.contains("房颤消融"))   // no target, not do-not-translate → not sent to MT
        #expect(store.subtitleCorrectionEntries().contains { $0.term == "温凯杰" && $0.aliases.contains("温开杰") })
        #expect(store.whisperPrompt(sessionHotwords: "张玮", language: .zh, modelID: "ggml-base.bin").hasPrefix("以下内容包含专有名词与人名：张玮"))

        let learned = store.learnCorrection(wrong: "Kubemetes", right: "Kubernetes")
        #expect(learned?.term == "Kubernetes")
        let brandNew = store.learnCorrection(wrong: "露卡", right: "LocalOCR")
        #expect(brandNew?.path == ["user", "learned"])
        #expect(store.ocrCorrector()?.correct("用露卡识别").text == "用LocalOCR识别")

        let preset = store.createScenePreset(name: "例会", sessionTerms: "张玮", includeSelection: true)
        #expect(FileManager.default.fileExists(atPath: store.scenePresetFileURL(preset.id)?.path ?? ""))
        store.setPack(pack.id, selected: false)
        #expect(!store.isPackSelected(pack.id))
        #expect(store.applyScenePreset(preset.id)?.sessionTerms == "张玮")
        #expect(store.isPackSelected(pack.id))
        store.saveNow()

        let reopened = LexiconStore(termPackManager: packs, glossaryStore: glossary, stateURL: stateURL)
        #expect(reopened.scenePresets.map(\.name) == ["例会"])
        #expect(reopened.activeScenePresetID == preset.id)
        #expect(reopened.learnedCorrections.contains { $0.right == "Kubernetes" && $0.wrong == ["Kubemetes"] })
        #expect(reopened.isPackSelected(pack.id))
        #expect(reopened.stats["kubernetes"]?.learnedVariants == ["Kubemetes"])
        #expect(reopened.selectedEntries().contains { $0.term == "LocalOCR" })
    }
}
