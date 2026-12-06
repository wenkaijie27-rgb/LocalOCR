import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Phase 3 Translation & Japanese OCR Tests")
struct Phase3TranslationAndJapaneseTests {
    @Test("Strict ModelLineageMatcher requires same direct lineage AND exact same parameter scale")
    func strictModelUpgradeMatching() {
        #expect(ModelLineageMatcher.isStrictUpgrade(
            installed: "mlx-community/HY-MT1.5-1.8B-4bit",
            candidate: "mlx-community/HY-MT2.0-1.8B-4bit"
        ) == true)

        #expect(ModelLineageMatcher.isStrictUpgrade(
            installed: "mlx-community/HY-MT1.5-1.8B-4bit",
            candidate: "mlx-community/HY-MT2.0-7B-4bit"
        ) == false)

        #expect(ModelLineageMatcher.isStrictUpgrade(
            installed: "mlx-community/HY-MT1.5-1.8B-4bit",
            candidate: "mlx-community/TranslateGemma-2.0-1.8B-4bit"
        ) == false)

        #expect(ModelLineageMatcher.isStrictUpgrade(
            installed: "mlx-community/HY-MT1.5-1.8B-4bit",
            candidate: "mlx-community/HY-MT1.5-1.8B-8bit"
        ) == false)

        #expect(ModelLineageMatcher.isStrictUpgrade(
            installed: "mlx-community/PaddleOCR-VL-1.6-5bit",
            candidate: "mlx-community/PaddleOCR-VL-2.0-5bit"
        ) == false) // Note: PaddleOCR-VL has no parameter size token, strictly guarded
    }

    @Test("ModelLineageMatcher handles versioned parameter models cleanly")
    func versionedParamLineageMatching() {
        #expect(ModelLineageMatcher.isStrictUpgrade(
            installed: "mlx-community/Qwen3-8B-4bit",
            candidate: "mlx-community/Qwen3.5-8B-4bit"
        ) == true)

        #expect(ModelLineageMatcher.isStrictUpgrade(
            installed: "mlx-community/Qwen3-8B-4bit",
            candidate: "mlx-community/Qwen3.5-14B-4bit"
        ) == false)

        #expect(ModelLineageMatcher.isStrictUpgrade(
            installed: "mlx-community/HY-MT2.0-1.8B-4bit",
            candidate: "mlx-community/HY-MT1.5-1.8B-4bit"
        ) == false)
    }

    @Test("Detects vertical Japanese manga bubbles and orders columns right-to-left")
    func verticalJapaneseBubbleOrdering() {
        // Rightmost speech bubble (2 columns, right-to-left): 「今日も」「ありがとう」
        let b1Col1 = VisionLine(text: "今日も", confidence: 0.96, minX: 0.80, maxX: 0.85, minY: 0.12, maxY: 0.34)
        let b1Col2 = VisionLine(text: "ありがとう", confidence: 0.95, minX: 0.72, maxX: 0.77, minY: 0.14, maxY: 0.42)

        // Left speech bubble further left (x ~ 0.25): 「また明日」
        let b2Col1 = VisionLine(text: "また明日", confidence: 0.97, minX: 0.24, maxX: 0.29, minY: 0.16, maxY: 0.40)

        // Intentionally scramble order (left bubble first, left column before right column)
        let scrambled = [b2Col1, b1Col2, b1Col1]
        let (ordered, isVert) = VerticalTextLayout.assembleReadingOrder(scrambled)

        #expect(isVert == true)
        #expect(ordered == "今日もありがとう\nまた明日")

        // Ensure OCRRouter does not falsely trigger MLX table routing on vertical manga bubbles
        let analysis = VisionAnalysisResult(
            text: ordered,
            lines: scrambled,
            tableCount: 0,
            listCount: 0,
            paragraphCount: 2,
            hasTitle: false,
            isVerticalJapanese: isVert,
            elapsedMs: 120
        )
        let decision = OCRRouter.decide(
            geometry: ImageGeometry(pixelWidth: 800, pixelHeight: 1100),
            vision: analysis,
            mode: .auto
        )
        #expect(decision.useMLX == false)
    }

    @MainActor
    @Test("Default Phase 3 translation settings and translatedPDF export format")
    func defaultTranslationSettings() {
        let suiteName = "localocr.tr.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.translationEngine == .google)
        #expect(settings.translationTargetLang == .zhHans)
        #expect(settings.autoTranslateScreenshot == true)
        #expect(settings.copyTranslationToClipboard == false)
        #expect(settings.selectedTranslationModel == AppSettings.defaultTranslationModel)
        #expect(BatchExportFormat.allCases.contains(.translatedPDF))
    }

    @Test("TranslationPersona presets and BYOK provider URLs match M1 spec")
    func translationPersonasAndBYOKPresets() {
        #expect(TranslationPersona.allCases.count == 6)
        #expect(TranslationPersona.comic.systemPrompt().lowercased().contains("manga/comic"))
        #expect(TranslationPersona.custom.systemPrompt(customPrompt: "Keep katakana").contains("Keep katakana"))
        #expect(TranslationPersona.custom.systemPrompt(customPrompt: "  ") == TranslationPersona.general.systemPrompt())
        #expect(BYOKProviderPreset.deepseek.defaultBaseURL == "https://api.deepseek.com/v1")
        #expect(BYOKProviderPreset.ollama.defaultBaseURL == "http://127.0.0.1:11434/v1")
        #expect(TranslationEngine.customAPI.backendKey == "openai_compat")
    }

    @MainActor
    @Test("GlossaryStore manages profiles, entries, formattedPrompt, and CSV round-trip")
    func glossaryStoreCRUDAndCSV() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_glossary_test_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let jsonURL = tmpDir.appendingPathComponent("glossaries.json")
        let store = GlossaryStore(storeURL: jsonURL, seedTranscribeBasePath: tmpDir.path)
        let profile = store.addProfile(name: "测试漫画")
        store.addEntry(profileID: profile.id, source: "先輩", target: "学长")
        store.addEntry(profileID: profile.id, source: "AI", target: "")

        let prompt = store.formattedPrompt(forIDString: profile.id.uuidString, fallbackTranscribePath: tmpDir.path)
        #expect(prompt.contains("先輩 -> 学长"))
        #expect(prompt.contains("AI"))
        // Empty glossary ID must never fall back to legacy Whisper terms.txt
        try "FongCyte flow cytometry".write(to: tmpDir.appendingPathComponent("terms.txt"), atomically: true, encoding: .utf8)
        #expect(store.formattedPrompt(forIDString: "", fallbackTranscribePath: tmpDir.path).isEmpty)

        let csvURL = tmpDir.appendingPathComponent("export.csv")
        try store.exportCSV(profileID: profile.id, to: csvURL)

        let importedProfile = store.addProfile(name: "导入验证")
        let addedCount = try store.importCSV(from: csvURL, into: importedProfile.id)
        #expect(addedCount == 2)
        let reloaded = store.activeProfile(idString: importedProfile.id.uuidString)
        #expect(reloaded?.entries.contains(where: { $0.source == "先輩" && $0.target == "学长" }) == true)
    }

    @Test("TranslationMemoryStore SQLite persists, reports stats, and clears cleanly")
    func translationMemorySQLiteRoundTrip() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_tm_test_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dbURL = tmpDir.appendingPathComponent("tm.sqlite3")
        let tm = TranslationMemoryStore(databaseURL: dbURL, maxEntries: 500)
        let key = TranslationMemoryStore.makeKey(
            engine: "openai_compat",
            modelTag: "deepseek-chat",
            targetLang: "zh-Hans",
            persona: "comic",
            glossary: "先輩 -> 学长",
            text: "先輩、おはよう！"
        )

        #expect(await tm.get(key: key) == nil)
        await tm.put(key: key, value: "学长，早上好！")
        #expect(await tm.get(key: key) == "学长，早上好！")

        let statsAfterPut = await tm.stats()
        #expect(statsAfterPut.entryCount == 1)

        await tm.clearAll()
        #expect(await tm.get(key: key) == nil)
        let statsAfterClear = await tm.stats()
        #expect(statsAfterClear.entryCount == 0)
    }

    @Test("Subtitle parsers support SRT/VTT/ASS and writeASSFile puts Original on top and Translation below")
    func subtitleParsersAndASSOrder() throws {
        let srtRaw = """
        1
        00:00:01,000 --> 00:00:03,000
        Hello world!
        """
        let vttRaw = """
        WEBVTT

        00:01.000 --> 00:03.500
        <b>Hello</b> from VTT
        """
        let assRaw = """
        [Events]
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\\b1}Original Line{\\b0}\\NSecond Line
        """

        let srtCues = TranslationService.parseSubtitleCues(srtRaw, fileExtension: "srt")
        let vttCues = TranslationService.parseSubtitleCues(vttRaw, fileExtension: "vtt")
        let assCues = TranslationService.parseSubtitleCues(assRaw, fileExtension: "ass")

        #expect(srtCues.count == 1 && srtCues[0].text == "Hello world!")
        #expect(vttCues.count == 1 && vttCues[0].text == "Hello from VTT")
        #expect(assCues.count == 1 && assCues[0].text == "Original Line\nSecond Line")

        let tmpOut = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_ass_\(UUID().uuidString).ass")
        defer { try? FileManager.default.removeItem(at: tmpOut) }

        try TranslationService.writeASSFile(
            cues: srtCues,
            translations: ["你好世界！"],
            to: tmpOut,
            mode: .bilingual
        )
        let assOut = try String(contentsOf: tmpOut, encoding: .utf8)
        #expect(assOut.contains("{\\rOriginal}Hello world!\\N{\\rTranslation}你好世界！"))
    }

    @MainActor
    @Test("M2 ComicSFXStrategy & comic typesetting defaults prioritize side-note SFX and vertical bubbles")
    func m2ComicSettingsDefaults() {
        let suiteName = "localocr.m2.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.comicSFXStrategy == .sideNote)
        #expect(settings.comicVerticalTypesetting == true)
        #expect(settings.comicPDFCompressionEnabled == true)
        #expect(ComicSFXStrategy.allCases.map(\.rawValue) == ["side_note", "skip", "replace"])
    }
}
