import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Speaker attribution")
struct SpeakerAttributionTests {
    // MARK: Word timings

    @Test func whisperTokensSkipSpecialAndKeepTimes() {
        let json = """
        {"transcription":[{"text":"然后第八周","offsets":{"from":0,"to":2000},"tokens":[
          {"text":"[_BEG_]","offsets":{"from":0,"to":0}},
          {"text":"然后","offsets":{"from":100,"to":900}},
          {"text":"第八周","offsets":{"from":900,"to":1800}},
          {"text":"[_TT_90]","offsets":{"from":1800,"to":1800}}]}]}
        """
        let words = WhisperWordTimings.words(fromJSON: Data(json.utf8))
        #expect(words.map(\.text) == ["然后", "第八周"])
        #expect(words[0].start == 0.1 && words[1].end == 1.8)
    }

    @Test func characterSplitOverTwoTokensIsJoined() {
        // "好" is E5 A5 BD: the first token holds E5 A5, the second BD + "的".
        var data = Data(#"{"transcription":[{"text":"你好的","offsets":{"from":0,"to":900},"tokens":["#.utf8)
        data += Data(#"{"text":"你","offsets":{"from":0,"to":300}},{"text":""#.utf8)
        data += Data([0xE5, 0xA5])
        data += Data(#"","offsets":{"from":300,"to":500}},{"text":""#.utf8)
        data += Data([0xBD])
        data += Data(#"的","offsets":{"from":500,"to":900}}]}]}"#.utf8)
        let words = WhisperWordTimings.words(fromJSON: data)
        #expect(words.map(\.text).joined() == "你好的")
        #expect(!words.contains { $0.text.contains("\u{FFFD}") })
        let hao = words.first { $0.text.contains("好") }
        #expect(hao?.start == 0.3)
    }

    // MARK: Words to speakers

    @Test func wordsTakeTheTurnTheyOverlapMost() {
        let words = [TimedWord(text: "a", start: 0, end: 1), TimedWord(text: "b", start: 1.9, end: 2.6), TimedWord(text: "c", start: 5, end: 5.5)]
        let turns = [SpeakerTurn(speaker: "S1", start: 0, end: 2), SpeakerTurn(speaker: "S2", start: 2, end: 4)]
        #expect(SpeakerAttribution.assign(words: words, turns: turns) == ["S1", "S2", nil])
    }

    @Test func oneWordIslandIsJitter() {
        let words = (0..<3).map { TimedWord(text: "w", start: Double($0), end: Double($0) + 0.2) }
        #expect(SpeakerAttribution.smoothIslands(["A", "B", "A"], words: words) == ["A", "A", "A"])
        let long = [words[0], TimedWord(text: "w", start: 1, end: 2), words[2]]
        #expect(SpeakerAttribution.smoothIslands(["A", "B", "A"], words: long) == ["A", "B", "A"])
    }

    @Test func gapContextListsTheLastTwoSpeakers() {
        let labels: [String?] = ["A", "B", "B", nil, nil, "B", "C"]
        let gaps = SpeakerAttribution.gaps(in: labels)
        #expect(gaps == [3..<5])
        let ctx = SpeakerAttribution.context(of: gaps[0], labels: labels)
        #expect(ctx.previous == ["B", "A"])
        #expect(ctx.next == "B")
    }

    // MARK: Short replies

    let centroids: [String: [Float]] = ["A": [1, 0, 0], "B": [0, 1, 0], "C": [0, 0, 1]]

    @Test func replyGoesToTheVoiceItSoundsLike() {
        let tag = GapResolver.resolve(duration: 0.8, previous: ["A", "B"], next: "A", embedding: [0.2, 0.9, 0], centroids: centroids)
        #expect(tag == .speaker("B"))
    }

    @Test func listenerPriorBreaksANearTie() {
        // Slightly closer to A (who holds the floor), but within the margin the prior gives the listener.
        let near: [Float] = [0.62, 0.6, 0]
        let withPrior = GapResolver.resolve(duration: 0.8, previous: ["A", "B"], next: "A", embedding: near, centroids: centroids)
        #expect(withPrior == .uncertain)
        let clearer: [Float] = [0.6, 0.68, 0]
        #expect(GapResolver.resolve(duration: 0.8, previous: ["A", "B"], next: "A", embedding: clearer, centroids: centroids) == .speaker("B"))
        // Without the floor (A then reply then B) the same voice is not enough.
        #expect(GapResolver.resolve(duration: 0.8, previous: ["A", "B"], next: "B", embedding: [0.6, 0.65, 0], centroids: centroids) == .uncertain)
    }

    @Test func replyOnlyChoosesBetweenTheLastTwo() {
        // Sounds like C, but C is not in the conversation: unclear rather than a guess.
        let tag = GapResolver.resolve(duration: 0.8, previous: ["A", "B"], next: "A", embedding: [0.1, 0.1, 1], centroids: centroids)
        #expect(tag == .uncertain)
    }

    @Test func longGapIsMatchedAgainstEveryone() {
        let tag = GapResolver.resolve(duration: 6, previous: ["A", "B"], next: "A", embedding: [0.1, 0.1, 1], centroids: centroids)
        #expect(tag == .speaker("C"))
    }

    @Test func noVoiceMeansUnsureUnlessThereIsOnePerson() {
        #expect(GapResolver.resolve(duration: 0.8, previous: ["A", "B"], next: "A", embedding: nil, centroids: centroids) == .uncertain)
        #expect(GapResolver.resolve(duration: 0.8, previous: ["A"], next: "A", embedding: nil, centroids: ["A": [1, 0]]) == .speaker("A"))
    }

    // MARK: Clusters

    func cluster(_ id: String, _ talk: Double, around v: [Float], spread: Float, count: Int) -> SpeakerCluster {
        let samples = (0..<count).map { i -> [Float] in
            v.enumerated().map { j, x in x + spread * Float(((i * 7 + j * 3) % 5) - 2) / 2 }
        }
        return SpeakerCluster(id: id, talkSeconds: talk, centroid: SpeakerAttributionPipeline.mean(samples) ?? v, samples: samples)
    }

    @Test func splitPersonIsMerged() {
        let a = cluster("A", 600, around: [1, 0.1, 0, 0], spread: 0.1, count: 10)
        let a2 = cluster("A2", 40, around: [0.95, 0.2, 0.05, 0], spread: 0.1, count: 5)
        let b = cluster("B", 300, around: [0, 1, 0, 0.1], spread: 0.1, count: 10)
        #expect(SpeakerClusterMerger.plan([a, a2, b]) == ["A2": "A"])
    }

    @Test func similarButDistinctPeopleStaySeparate() {
        // Averages 0.65 apart, each person's turns clearly closer to their own average (like two students).
        let a = cluster("A", 240, around: [1, 0.55, 0, 0], spread: 0.25, count: 12)
        let b = cluster("B", 130, around: [0.55, 1, 0.3, 0], spread: 0.25, count: 12)
        #expect(SpeakerClusterMerger.plan([a, b]).isEmpty)
        // A count of one person is only a hint: it lowers the bar, but voices this far apart still stay apart.
        let c = cluster("C", 100, around: [0, 0, 1, 0], spread: 0.1, count: 8)
        #expect(SpeakerClusterMerger.plan([a, c], countHint: 1).isEmpty)
    }

    @Test func countHintMergesTheClosestPair() {
        let a = cluster("A", 240, around: [1, 0.55, 0, 0], spread: 0.25, count: 12)
        let b = cluster("B", 130, around: [0.55, 1, 0.3, 0], spread: 0.25, count: 12)
        #expect(SpeakerClusterMerger.plan([a, b], countHint: 1) == ["B": "A"])
    }

    @Test func tinyClusterNeedsCloseAverages() {
        let a = cluster("A", 600, around: [1, 0, 0], spread: 0.05, count: 10)
        let close = SpeakerCluster(id: "x", talkSeconds: 3, centroid: [0.95, 0.1, 0], samples: [])
        let far = SpeakerCluster(id: "y", talkSeconds: 3, centroid: [0.6, 0.8, 0], samples: [])
        #expect(SpeakerClusterMerger.plan([a, close, far]) == ["x": "A"])
    }

    // MARK: Cues

    @Test func cueIsSplitWhereTheSpeakerChanges() {
        let cues = [SubtitleCue(index: "1", timing: "00:00:01,000 --> 00:00:05,000", text: "要不要这个处理了数据的？要，要，要。")]
        let words = [
            TimedWord(text: "要不要", start: 1.0, end: 1.6), TimedWord(text: "这个", start: 1.6, end: 2.0),
            TimedWord(text: "处理了", start: 2.0, end: 2.6), TimedWord(text: "数据的", start: 2.6, end: 3.2),
            TimedWord(text: "要", start: 3.6, end: 3.8), TimedWord(text: "要", start: 3.9, end: 4.1), TimedWord(text: "要", start: 4.2, end: 4.5),
        ]
        let tags: [SpeakerTag?] = [.speaker("S2"), .speaker("S2"), .speaker("S2"), .speaker("S2"), .speaker("S1"), .speaker("S1"), .speaker("S1")]
        let (out, names) = SpeakerCueLabeler.label(cues: cues, words: words, tags: tags, chinese: true)
        #expect(out.map(\.text) == ["说话人 1：要不要这个处理了数据的？", "说话人 2：要，要，要。"])
        #expect(names == ["说话人 1", "说话人 2"])
        #expect(out[0].timing == "00:00:01,000 --> 00:00:03,600")
        #expect(out[1].timing == "00:00:03,600 --> 00:00:05,000")
    }

    @Test func correctedTextStillLinesUp() {
        // The corrector changed 心肩 to 心尖 and tidy added punctuation; the words still line up.
        let cues = [SubtitleCue(index: "1", timing: "00:00:00,000 --> 00:00:03,000", text: "到心尖，就是下半部分。"),
                    SubtitleCue(index: "2", timing: "00:00:03,000 --> 00:00:04,000", text: "哦，好。")]
        let words = [TimedWord(text: "到心肩", start: 0, end: 1), TimedWord(text: "就是下半部分", start: 1, end: 2.8), TimedWord(text: "哦好", start: 3.1, end: 3.6)]
        let tags: [SpeakerTag?] = [.speaker("T"), .speaker("T"), .uncertain]
        let (out, _) = SpeakerCueLabeler.label(cues: cues, words: words, tags: tags, chinese: true)
        #expect(out.map(\.text) == ["说话人 1：到心尖，就是下半部分。", "说话人 ?：哦，好。"])
    }

    @Test func englishLabels() {
        let cues = [SubtitleCue(index: "1", timing: "00:00:00,000 --> 00:00:02,000", text: "Hello there.")]
        let (out, _) = SpeakerCueLabeler.label(cues: cues, words: [TimedWord(text: " Hello there", start: 0, end: 1.5)], tags: [.speaker("S1")], chinese: false)
        #expect(out.map(\.text) == ["Speaker 1: Hello there."])
    }
}

/// Runs the whole speaker step on a real recording when its files are given (never in a normal test run, and the
/// recording never enters the repository): LOCALOCR_SPEAKER_WAV, _JSON (whisper -ojf), _SRT, _TOOL, _MODELS, _OUT.
@Suite("Speaker attribution on a real recording")
struct SpeakerAttributionRealRecordingTests {
    static let env = ProcessInfo.processInfo.environment

    @Test(.enabled(if: env["LOCALOCR_SPEAKER_WAV"] != nil))
    func realRecording() async throws {
        let e = Self.env
        let tool = SpeakerDiarizerTool(executable: e["LOCALOCR_SPEAKER_TOOL"]!, models: URL(fileURLWithPath: e["LOCALOCR_SPEAKER_MODELS"]!))
        let hint = e["LOCALOCR_SPEAKER_HINT"].flatMap(Int.init)
        let result = try await SpeakerAttributionPipeline.run(
            tool: tool, wavPath: e["LOCALOCR_SPEAKER_WAV"]!, whisperJSON: URL(fileURLWithPath: e["LOCALOCR_SPEAKER_JSON"]!),
            chinese: true, countHint: hint)
        // As the subtitle pipeline does: Simplified Chinese, then tidy.
        let srt = SubtitleTidy.tidySRT(SubtitleManager.simplifiedChinese(try String(contentsOfFile: e["LOCALOCR_SPEAKER_SRT"]!, encoding: .utf8)), chinese: true)
        let cues = TranslationService.parseSubtitleCues(srt, fileExtension: "srt")
        let (labelled, names) = result.apply(to: cues, chinese: true)
        let out = URL(fileURLWithPath: e["LOCALOCR_SPEAKER_OUT"]!)
        try SubtitleTermProcessor.renderSRT(cues: labelled).write(to: out, atomically: true, encoding: .utf8)
        func minutes(_ talk: [String: Double]) -> String {
            talk.sorted { $0.value > $1.value }.map { "\($0.key) \(String(format: "%.1f", $0.value / 60))" }.joined(separator: ", ")
        }
        print("SPEAKERS before: \(minutes(result.talkBefore))")
        print("SPEAKERS after: \(minutes(result.talkAfter))")
        print("SPEAKERS names \(names.count), cues \(cues.count) -> \(labelled.count), words \(result.words.count), uncertain words \(result.uncertainWords)")
        #expect(!labelled.isEmpty)
    }
}

@Suite("Speakers in the editor and the model page")
@MainActor
struct SpeakerEditorAndCatalogTests {
    func session(_ texts: [String]) -> SubtitleProofreadSession {
        let cues = texts.enumerated().map { SubtitleCue(index: String($0.offset + 1), timing: "00:00:0\($0.offset),000 --> 00:00:0\($0.offset + 1),000", text: $0.element) }
        let s = SubtitleProofreadSession()
        s.open(SubtitleEditDocument(cues: cues, fileURL: URL(fileURLWithPath: "/tmp/none-\(UUID().uuidString).srt")))
        return s
    }

    @Test func renameChangesEveryLineAndUndoes() {
        let s = session(["说话人 1：好的。", "说话人 2：嗯。", "说话人 1：然后呢？", "说话人 ?：哦。"])
        #expect(s.speakerSummary.map(\.name) == ["说话人 1", "说话人 2", "说话人 ?"])
        #expect(s.renameSpeaker("说话人 1", to: "王老师") == 2)
        #expect(s.document?.cues.map(\.text) == ["王老师：好的。", "说话人 2：嗯。", "王老师：然后呢？", "说话人 ?：哦。"])
        #expect(s.speakerSummary.first == .init(name: "王老师", lines: 2))
        // A renamed speaker can be renamed again.
        #expect(s.renameSpeaker("王老师", to: "李老师") == 2)
        s.undo()
        s.undo()
        #expect(s.document?.cues.first?.text == "说话人 1：好的。")
    }

    @Test func renamingToAnExistingNameMerges() {
        let s = session(["说话人 1：好的。", "说话人 3：嗯。", "说话人 1：然后呢？"])
        s.renameSpeaker("说话人 3", to: "说话人 1")
        #expect(s.speakerSummary == [.init(name: "说话人 1", lines: 3)])
        #expect(s.statusMessage?.contains("合并") == true)
    }

    @Test func unsureLineGetsASpeaker() {
        let s = session(["说话人 1：好的。", "说话人 ?：哦，好。"])
        s.setSpeaker(at: 1, to: "说话人 1")
        #expect(s.document?.cues[1].text == "说话人 1：哦，好。")
    }

    @Test func plainSubtitlesHaveNoSpeakers() {
        let s = session(["时间：下午三点", "好的。"])
        #expect(!s.hasSpeakers)
    }

    @Test func speakerModelIsInTheCatalogWithItsCredit() {
        let entry = ModelCatalog.entry(id: ModelCatalog.speakerDiarizationRepo)
        #expect(entry?.role == .speakers)
        #expect(entry?.runtime == .coreML)
        #expect(entry?.attribution?.contains("CC-BY-4.0") == true)
        #expect(ModelCatalog.defaultModelID(for: .speakers) == ModelCatalog.speakerDiarizationRepo)
        #expect(!ModelRole.speakers.isComingSoon)
        #expect(ModelFeature.subtitles.chain.contains { $0.role == .speakers && $0.optional })
    }

    @Test func speakerPipelineFolderIsOneModel() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let adapter = CoreMLRuntimeAdapter()
        for name in ["Segmentation", "FBank", "Embedding"] {
            let m = dir.appendingPathComponent("\(name).mlmodelc")
            try FileManager.default.createDirectory(at: m, withIntermediateDirectories: true)
            try Data([1]).write(to: m.appendingPathComponent("coremldata.bin"))
        }
        #expect(!adapter.validate(dir).ok)  // PldaRho and the PLDA parameters are missing
        let plda = dir.appendingPathComponent("PldaRho.mlmodelc")
        try FileManager.default.createDirectory(at: plda, withIntermediateDirectories: true)
        try Data([1]).write(to: plda.appendingPathComponent("coremldata.bin"))
        try Data("{}".utf8).write(to: dir.appendingPathComponent("plda-parameters.json"))
        #expect(adapter.validate(dir).ok)
        #expect(adapter.loadablePath(in: dir) == dir)
    }

    @Test func speakerSettingsSurviveABackup() throws {
        let defaults = UserDefaults(suiteName: "spk-\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        #expect(settings.subtitleSpeakerLabels == false)
        settings.subtitleSpeakerLabels = true
        settings.subtitleSpeakerCount = 4
        let data = try settings.exportBackupData(edition: "LocalOCR Full", appVersion: "test", includeGlossariesAndPresets: false)
        let other = AppSettings(defaults: UserDefaults(suiteName: "spk-\(UUID().uuidString)")!)
        _ = try other.importBackupData(data)
        #expect(other.subtitleSpeakerLabels && other.subtitleSpeakerCount == 4)
    }
}

/// Installs the speaker model the way the Models page does (download, test run, move into place) when asked:
/// LOCALOCR_SPEAKER_INSTALL_BASE (the runtime folder) and LOCALOCR_SPEAKER_TOOL.
@Suite("Word times with voice activity detection")
struct WordTimesWithVADTests {
    @Test func tokensOnTheShortTimelineAreSpreadOverTheirSegment() {
        let json = """
        {"transcription":[
         {"offsets":{"from":7000,"to":9000},"text":"你好","tokens":[{"text":"你","offsets":{"from":5000,"to":5500}},{"text":"好","offsets":{"from":5500,"to":6000}}]},
         {"offsets":{"from":20000,"to":21000},"text":"对","tokens":[{"text":"对","offsets":{"from":20100,"to":20600}}]}
        ]}
        """
        let words = WhisperWordTimings.words(fromJSON: Data(json.utf8))
        #expect(words.map(\.text) == ["你", "好", "对"])
        #expect(abs(words[0].start - 7) < 0.01 && abs(words[1].start - 8) < 0.01 && abs(words[1].end - 9) < 0.01)
        #expect(abs(words[2].start - 20.1) < 0.01)  // already inside its segment: unchanged
    }
}

@Suite("Speaker model install")
struct SpeakerModelInstallTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOCALOCR_SPEAKER_INSTALL_BASE"] != nil))
    func installForReal() async throws {
        let e = ProcessInfo.processInfo.environment
        let entry = try #require(ModelCatalog.entry(id: ModelCatalog.speakerDiarizationRepo))
        let base = e["LOCALOCR_SPEAKER_INSTALL_BASE"]!
        let paths = ModelInstallPaths(ocrBasePath: base, transcribeBasePath: "~/Transcribe")
        let environment = ModelSmokeEnvironment(speakerTool: e["LOCALOCR_SPEAKER_TOOL"])
        let outcome = await ModelInstallPipeline.run(entry, paths: paths, fetcher: HuggingFaceModelFetcher(), useMirror: false,
                                                     smokeTest: { await CoreMLRuntimeAdapter().smokeTest($0, role: .speakers, environment: environment) },
                                                     progress: { _, _ in })
        print("INSTALL \(outcome)")
        guard case .installed(_, let path, _) = outcome else { Issue.record("not installed: \(outcome)"); return }
        #expect(CoreMLRuntimeAdapter().validate(path).ok)
        let located = ModelLocator.locate(id: entry.id, role: .speakers, ocrBasePath: base, transcribeBasePath: "~/Transcribe")
        #expect(located != nil)
    }
}

@Suite("Installs with the shared blob store")
struct SharedBlobInstallTests {
    @Test func sharedBlobsComeAlongAndKeptCopiesStillResolve() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("blobs-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let paths = ModelInstallPaths(ocrBasePath: root.appendingPathComponent("ocr").path, transcribeBasePath: root.appendingPathComponent("tr").path)
        let entry = ModelEntry(id: "org/model", displayName: "m", role: .inpaint, sizeDescription: "", description: "")

        // A staged download laid out like huggingface_hub 2.x: repo blob -> cache-wide blob.
        func stage(_ content: String, sha: String) throws -> (URL, URL) {
            let staging = root.appendingPathComponent("staging-\(UUID().uuidString)")
            let hub = staging.appendingPathComponent("hub")
            let repo = hub.appendingPathComponent("models--org--model")
            let shared = hub.appendingPathComponent("blobs/ab")
            try fm.createDirectory(at: shared, withIntermediateDirectories: true)
            try Data(content.utf8).write(to: shared.appendingPathComponent("ab\(sha)"))
            try "org/model\n".write(to: shared.appendingPathComponent("ab\(sha).refs"), atomically: true, encoding: .utf8)
            try fm.createDirectory(at: repo.appendingPathComponent("blobs"), withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: repo.appendingPathComponent("blobs/r\(sha)").path, withDestinationPath: "../../blobs/ab/ab\(sha)")
            let snap = repo.appendingPathComponent("snapshots/\(sha)")
            try fm.createDirectory(at: snap, withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: snap.appendingPathComponent("w.onnx").path, withDestinationPath: "../../blobs/r\(sha)")
            return (snap, staging)
        }

        let (snap1, staging1) = try stage("one", sha: "111")
        let (final1, _) = try ModelInstallPipeline.commit(entry, staged: snap1, staging: staging1, paths: paths)
        try fm.removeItem(at: staging1)
        #expect(try String(contentsOf: final1.appendingPathComponent("w.onnx"), encoding: .utf8) == "one")

        let (snap2, staging2) = try stage("two", sha: "222")
        let (final2, kept) = try ModelInstallPipeline.commit(entry, staged: snap2, staging: staging2, paths: paths)
        try fm.removeItem(at: staging2)
        #expect(try String(contentsOf: final2.appendingPathComponent("w.onnx"), encoding: .utf8) == "two")
        let keptFile = try #require(kept).appendingPathComponent("w.onnx")
        #expect(try String(contentsOf: keptFile, encoding: .utf8) == "one")
    }
}

/// The whole subtitle job with speaker labels, as the app runs it, when asked: LOCALOCR_SPEAKER_E2E_MEDIA (a
/// recording) and LOCALOCR_SPEAKER_E2E_OUT (an output folder; the recording's own folder is never written).
@Suite("Subtitle job with speakers")
@MainActor
struct SubtitleJobWithSpeakersTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOCALOCR_SPEAKER_E2E_MEDIA"] != nil), .timeLimit(.minutes(30)))
    func wholeJob() async throws {
        let e = ProcessInfo.processInfo.environment
        let settings = AppSettings(defaults: UserDefaults(suiteName: "spk-e2e-\(UUID().uuidString)")!)
        settings.subtitleLanguage = .zh
        settings.subtitleFormats = [.srt, .txt]
        settings.subtitleUseCustomOutputDir = true
        settings.subtitleCustomOutputDir = e["LOCALOCR_SPEAKER_E2E_OUT"]!
        settings.subtitleTranslateMode = .none
        settings.subtitleLLMProofreadMode = .off
        settings.subtitleSpeakerLabels = true
        settings.subtitleCustomHotwords = e["LOCALOCR_SPEAKER_E2E_TERMS"] ?? ""
        let manager = SubtitleManager(settings: settings)
        manager.addInputs([URL(fileURLWithPath: e["LOCALOCR_SPEAKER_E2E_MEDIA"]!)], autoStart: false)
        let started = Date()
        manager.startQueue()
        while true {
            try await Task.sleep(for: .seconds(2))
            if case .running = manager.jobState { continue }
            if case .idle = manager.jobState, Date().timeIntervalSince(started) < 10 { continue }
            break
        }
        print("E2E state \(manager.jobState) in \(Int(Date().timeIntervalSince(started))) s")
        print("E2E notices \(ModelNoticeCenter.shared.notices.map { $0.localizedText(.zhHans) })")
        if case .done(_, let outputs) = manager.items.first?.status { print("E2E outputs \(outputs.map(\.name))") }
        #expect(ModelNoticeCenter.shared.notices.filter { $0.role == .speakers }.isEmpty)
    }
}
