import CoreGraphics
import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v1.4.0 Auto-Update, Settings Backup, Zero-Stuck Parallax & Subtitle Terminology Tests")
struct V140FeaturesTests {
    @Test("SemanticVersion parses, formats, and compares release and prerelease tags")
    func semanticVersionOrdering() {
        let v130 = SemanticVersion(parsing: "v1.3.0")!
        let v140 = SemanticVersion(parsing: "1.4.0")!
        let v140Beta = SemanticVersion(parsing: "v1.4.0-beta.1")!
        let v141 = SemanticVersion(parsing: "v1.4.1")!

        #expect(v130 < v140Beta)
        #expect(v140Beta < v140)
        #expect(v140 < v141)
        #expect(v140.formatted == "1.4.0")
        #expect(SemanticVersion(parsing: "invalid") == nil)
    }

    @Test("AppUpdateManager matches Picktype and legacy LocalOCR arm64/x86_64 release zip assets accurately")
    func releaseAssetSelection() {
        let assets = [
            GitHubReleaseAssetPayload(name: "Picktype-AppleSilicon-v2.0.0-arm64.dmg", size: 5_800_000, browser_download_url: "https://example.com/full.dmg"),
            GitHubReleaseAssetPayload(name: "Picktype-AppleSilicon-v2.0.0-arm64.zip", size: 4_900_000, browser_download_url: "https://example.com/full.zip"),
            GitHubReleaseAssetPayload(name: "Picktype-Lite-v2.0.0-Intel-macOS26.dmg", size: 4_400_000, browser_download_url: "https://example.com/lite.dmg"),
            GitHubReleaseAssetPayload(name: "Picktype-Lite-v2.0.0-Intel-macOS26.zip", size: 3_800_000, browser_download_url: "https://example.com/lite.zip"),
        ]

        let fullAsset = AppUpdateManager.selectAsset(from: assets, edition: .full)
        let liteAsset = AppUpdateManager.selectAsset(from: assets, edition: .lite)

        #expect(fullAsset?.name == "Picktype-AppleSilicon-v2.0.0-arm64.zip")
        #expect(liteAsset?.name == "Picktype-Lite-v2.0.0-Intel-macOS26.zip")

        let redirectURL = URL(string: "https://github.com/wenkaijie27-rgb/LocalOCR/releases/tag/v2.0.0")!
        #expect(AppUpdateManager.extractTagFromRedirectURL(redirectURL) == "v2.0.0")
        #expect(AppUpdateManager.expectedAssetName(tag: "v2.0.0", edition: .full) == "Picktype-AppleSilicon-v2.0.0-arm64.zip")
        #expect(AppUpdateManager.expectedAssetName(tag: "v2.0.0", edition: .lite) == "Picktype-Lite-v2.0.0-Intel-macOS26.zip")
        #expect(TermPackCatalog.builtIn.first { $0.id == "thuocl-car" }?.category == .industry)
        #expect(TermPackCatalog.builtIn.filter { $0.category == .medical }.count >= 10)
    }

    @Test("SettingsBackupCodec roundtrips settings, excludes secrets, and skips unwritable paths on import")
    @MainActor
    func settingsBackupRoundtripAndPathSafety() throws {
        let srcSuite = "localocr.v140.backup.src.\(UUID().uuidString)"
        let dstSuite = "localocr.v140.backup.dst.\(UUID().uuidString)"
        guard let srcDefaults = UserDefaults(suiteName: srcSuite),
              let dstDefaults = UserDefaults(suiteName: dstSuite) else {
            Issue.record("Failed to allocate UserDefaults suites")
            return
        }
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
        }

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_test_backup_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let srcSettings = AppSettings(defaults: srcDefaults)
        srcSettings.appAppearanceMode = .light
        srcSettings.buttonHoverStyle = .glassHighlight
        srcSettings.autoCheckAppUpdates = false
        srcSettings.subtitleCustomHotwords = "温凯杰, LocalOCR"
        srcSettings.subtitlePhoneticCorrectionEnabled = false
        srcSettings.subtitleLLMProofreadMode = .always
        srcSettings.scrollCaptureOutputDir = "/nonexistent_root_volume/CustomMac/Pictures"

        let srcGlossary = GlossaryStore(directoryURL: tmp.appendingPathComponent("src/gloss", isDirectory: true), legacyStoreURL: tmp.appendingPathComponent("src/none.json"))
        let prof = srcGlossary.addProfile(name: "测试专词库")
        srcGlossary.addEntry(profileID: prof.id, source: "MLX", target: "苹果机器学习框架")
        let srcLexicon = LexiconStore(termPackManager: nil, glossaryStore: srcGlossary, stateURL: tmp.appendingPathComponent("src/lexicon_state.json"))
        _ = srcLexicon.createScenePreset(name: "产品评审", sessionTerms: "温凯杰, LocalOCR", includeSelection: false)

        let data = try srcSettings.exportBackupData(
            edition: "LocalOCR Full",
            appVersion: "1.4.0",
            glossaryStore: srcGlossary,
            lexiconStore: srcLexicon,
            includeGlossariesAndPresets: true
        )
        let jsonString = String(data: data, encoding: .utf8) ?? ""
        #expect(!jsonString.contains("apiKey"))

        let dstSettings = AppSettings(defaults: dstDefaults)
        let originalDefaultScrollDir = dstSettings.scrollCaptureOutputDir
        let dstGlossary = GlossaryStore(directoryURL: tmp.appendingPathComponent("dst/gloss", isDirectory: true), legacyStoreURL: tmp.appendingPathComponent("dst/none.json"))
        let dstLexicon = LexiconStore(termPackManager: nil, glossaryStore: dstGlossary, stateURL: tmp.appendingPathComponent("dst/lexicon_state.json"))

        let result = try dstSettings.importBackupData(
            data,
            glossaryStore: dstGlossary,
            lexiconStore: dstLexicon,
            pathValidator: { path in !path.hasPrefix("/nonexistent_root_volume") && SettingsBackupCodec.isPathUsableOnCurrentMac(path) }
        )

        #expect(dstSettings.appAppearanceMode == .light)
        #expect(dstSettings.buttonHoverStyle == .glassHighlight)
        #expect(dstSettings.autoCheckAppUpdates == false)
        #expect(dstSettings.subtitleCustomHotwords == "温凯杰, LocalOCR")
        #expect(dstSettings.subtitlePhoneticCorrectionEnabled == false)
        #expect(dstSettings.subtitleLLMProofreadMode == .always)
        #expect(dstSettings.scrollCaptureOutputDir == originalDefaultScrollDir)
        #expect(result.skippedUnwritablePaths.contains("/nonexistent_root_volume/CustomMac/Pictures"))
        #expect(dstLexicon.scenePresets.map(\.name) == ["产品评审"])
        #expect(result.importedPresetCount == 1)
        #expect(dstGlossary.profiles.contains { $0.name == "测试专词库" })
    }

    @Test("ParallaxHoverStore resets previous button synchronously when switching and clears on .none")
    @MainActor
    func parallaxHoverStoreResetsCleanly() {
        let store = ParallaxHoverStore(hoverStyle: .appleTVParallax)
        let size = CGSize(width: 120, height: 60)

        store.update(id: "btnA", point: CGPoint(x: 90, y: 15), size: size)
        #expect(store.state(for: "btnA").isHovered == true)
        #expect(store.activeID == "btnA")

        // Moving directly onto btnB without an intermediate mouseExited on btnA MUST reset btnA synchronously.
        store.update(id: "btnB", point: CGPoint(x: 30, y: 45), size: size)
        #expect(store.state(for: "btnA").isHovered == false)
        #expect(store.state(for: "btnA").normX == 0)
        #expect(store.state(for: "btnA").normY == 0)
        #expect(store.state(for: "btnB").isHovered == true)
        #expect(store.activeID == "btnB")

        store.hoverStyle = .none
        #expect(store.state(for: "btnB").isHovered == false)
        #expect(store.activeID == nil)

        store.update(id: "btnA", point: CGPoint(x: 60, y: 30), size: size)
        #expect(store.state(for: "btnA").isHovered == false)
    }

    @Test("TermPackParser parses THUOCL TSV, Markdown tables, Textile tables, and alias pairs")
    func termPackParserFormats() {
        let thuoclSample = """
        神经网络\t42000
        大语言模型 18500
        深度学习\t12000
        """
        let thuocl = TermPackParser.parse(raw: thuoclSample, formatHint: .thuoclTSV)
        #expect(thuocl.count == 3)
        #expect(thuocl.first?.term == "神经网络")
        #expect(thuocl.first?.weight == 42000)

        let mdTableSample = """
        | English | Mandarin | Datasets |
        |---|---|---:|
        | [Machine Translation](https://example.com) | 机器翻译 | 46 |
        | [Named Entity Recognition](https://example.com) | 命名实体识别/专名辨识 | 25 |
        """
        let md = TermPackParser.parse(raw: mdTableSample, formatHint: .pipeTable)
        let mdTerms = Set(md.map(\.term))
        #expect(mdTerms.contains("Machine Translation"))
        #expect(mdTerms.contains("机器翻译"))
        #expect(mdTerms.contains("命名实体识别"))
        #expect(mdTerms.contains("专名辨识"))

        let customRaw = """
        温开杰=>温凯杰
        LocalOCR, CoreML, Whisper
        """
        let custom = TermPackParser.parse(raw: customRaw, formatHint: nil)
        #expect(custom.contains { $0.term == "温凯杰" && $0.aliases == ["温开杰"] })
        #expect(custom.contains { $0.term == "LocalOCR" })
        #expect(custom.contains { $0.term == "CoreML" })
    }

    @Test("SubtitleTermProcessor prioritizes user names inside Whisper budget and fixes homophones accurately")
    func subtitleTermPromptAndPhoneticCorrection() {
        let largePack: [TermPackEntry] = (1...250).map { idx in
            TermPackEntry(term: "专业术语编号\(idx)", weight: 1000 - idx)
        } + [
            TermPackEntry(term: "自然语言处理", weight: 5000),
        ]

        let lexiconEntries = largePack.map {
            LexiconEntry(id: "pack#\($0.term)", term: $0.term, path: ["cat:custom", "pack:test"], freq: $0.weight)
        }
        let session = SubtitleTermProcessor.parseCustomHotwords("温凯杰, 张玮, 温开杰=>温凯杰, LocalOCR").map(\.canonical)
        let alloc = LexiconAllocator.allocate(spec: .whisper(modelID: "ggml-large-v3-turbo.bin"), selected: lexiconEntries, sessionTerms: session)
        let prompt = LexiconAllocator.whisperPrompt(terms: alloc.frontTerms, language: .zh, budget: alloc.capacity)

        #expect(LexiconTokenEstimator.tokens(prompt) <= 224)
        #expect(Array(alloc.frontTerms.prefix(3)) == ["温凯杰", "张玮", "LocalOCR"])
        #expect(alloc.frontTerms.contains("自然语言处理"))
        #expect(!alloc.rearEntries.isEmpty)
        #expect(prompt.contains("温凯杰"))
        #expect(prompt.contains("张玮"))
        #expect(prompt.contains("LocalOCR"))

        let cues = [
            SubtitleCue(index: "1", timing: "00:00:01,000 --> 00:00:03,000", text: "大家好我是温开杰，今天介绍 localocr。"),
            SubtitleCue(index: "2", timing: "00:00:03,500 --> 00:00:06,000", text: "自然语盐处理在端侧运行很快，今天天气不错。"),
            SubtitleCue(index: "3", timing: "00:00:06,500 --> 00:00:08,500", text: "请章伟同学回答这个问题。"),
        ]

        let report = SubtitleTermProcessor.applyLocalPhoneticCorrection(
            cues: cues,
            customHotwords: "温凯杰, 张玮, LocalOCR",
            enabledPackEntries: largePack
        )

        #expect(report.correctedCues[0].text.contains("温凯杰"))
        #expect(report.correctedCues[0].text.contains("LocalOCR"))
        #expect(report.correctedCues[1].text.contains("自然语言处理"))
        #expect(report.correctedCues[1].text.contains("今天天气不错"))
        // "章伟" (zhang wei) vs "张玮" (zhang wei): exact homophone for user's custom name also matches cleanly,
        // and no false positives on normal phrases.
        #expect(report.correctedCues[2].text.contains("张玮"))
        #expect(report.directReplacementCount >= 3)
    }
}
