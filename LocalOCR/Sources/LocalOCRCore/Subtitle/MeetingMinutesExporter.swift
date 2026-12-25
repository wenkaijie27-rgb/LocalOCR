import Foundation

public struct MeetingMinutesOptions: Sendable, Equatable {
    public var title: String
    public var recordedAt: Date
    public var durationText: String?
    public var language: AppLanguage
    public var includeTimestamps: Bool
    public var mergeConsecutiveSpeakerTurns: Bool
    public var aiSummaryMarkdown: String?

    public init(
        title: String,
        recordedAt: Date = Date(),
        durationText: String? = nil,
        language: AppLanguage = .zhHans,
        includeTimestamps: Bool = true,
        mergeConsecutiveSpeakerTurns: Bool = true,
        aiSummaryMarkdown: String? = nil
    ) {
        self.title = title
        self.recordedAt = recordedAt
        self.durationText = durationText
        self.language = language
        self.includeTimestamps = includeTimestamps
        self.mergeConsecutiveSpeakerTurns = mergeConsecutiveSpeakerTurns
        self.aiSummaryMarkdown = aiSummaryMarkdown
    }
}

public struct MeetingMinutesTurn: Equatable, Sendable {
    public let speaker: String?
    public let startLabel: String
    public let endLabel: String
    public var lines: [String]

    public init(speaker: String?, startLabel: String, endLabel: String, lines: [String]) {
        self.speaker = speaker
        self.startLabel = startLabel
        self.endLabel = endLabel
        self.lines = lines
    }
}

/// Renders structured Markdown meeting minutes grouped by speaker, with optional local/BYOK AI summary.
public enum MeetingMinutesExporter {
    public nonisolated static func groupTurns(
        cues: [SubtitleCue],
        knownSpeakers: [String] = [],
        mergeConsecutive: Bool = true
    ) -> [MeetingMinutesTurn] {
        var turns: [MeetingMinutesTurn] = []
        for cue in cues {
            let trimmedRaw = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedRaw.isEmpty else { continue }
            let split = SubtitleProofreadSession.splitSpeaker(trimmedRaw, known: knownSpeakers)
            let speaker = split?.name
            let body = (split?.body ?? trimmedRaw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }

            let parsedTime = SubtitleTiming.parse(cue.timing)
            let startLabel = parsedTime.map { SubtitleTiming.label($0.start) } ?? ""
            let endLabel = parsedTime.map { SubtitleTiming.label($0.end) } ?? startLabel

            if mergeConsecutive, var last = turns.last, last.speaker == speaker {
                last.lines.append(body)
                turns[turns.count - 1] = MeetingMinutesTurn(
                    speaker: last.speaker,
                    startLabel: last.startLabel,
                    endLabel: endLabel.isEmpty ? last.endLabel : endLabel,
                    lines: last.lines
                )
            } else {
                turns.append(MeetingMinutesTurn(
                    speaker: speaker,
                    startLabel: startLabel,
                    endLabel: endLabel,
                    lines: [body]
                ))
            }
        }
        return turns
    }

    public nonisolated static func renderMarkdown(
        cues: [SubtitleCue],
        knownSpeakers: [String] = [],
        options: MeetingMinutesOptions
    ) -> String {
        let lang = options.language
        let turns = groupTurns(
            cues: cues,
            knownSpeakers: knownSpeakers,
            mergeConsecutive: options.mergeConsecutiveSpeakerTurns
        )

        let dateFmt = DateFormatter()
        dateFmt.dateFormat = "yyyy-MM-dd HH:mm"
        let dateText = dateFmt.string(from: options.recordedAt)

        var speakerCounts: [String: Int] = [:]
        var speakerOrder: [String] = []
        for turn in turns {
            if let s = turn.speaker, !s.isEmpty {
                if speakerCounts[s] == nil { speakerOrder.append(s) }
                speakerCounts[s, default: 0] += turn.lines.count
            }
        }

        var out: [String] = []
        out.append("# \(options.title)")
        out.append("")
        out.append("- **\(L10n.t("日期", "Date", lang))**：\(dateText)")
        if let duration = options.durationText, !duration.isEmpty {
            out.append("- **\(L10n.t("时长", "Duration", lang))**：\(duration)")
        }
        if !speakerOrder.isEmpty {
            let summary = speakerOrder
                .map { "\($0) (\(speakerCounts[$0] ?? 0) \(L10n.t("句", "lines", lang)))" }
                .joined(separator: "、")
            out.append("- **\(L10n.t("参会说话人", "Speakers", lang))**：\(summary)")
        } else {
            out.append("- **\(L10n.t("字幕句数", "Cue count", lang))**：\(cues.count)")
        }
        out.append("")

        out.append("## \(L10n.t("会议摘要与待办", "Summary & Action Items", lang))")
        out.append("")
        if let ai = options.aiSummaryMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines), !ai.isEmpty {
            out.append(ai)
        } else {
            out.append("### \(L10n.t("核心议题", "Key Topics", lang))")
            out.append("- ")
            out.append("")
            out.append("### \(L10n.t("关键结论", "Decisions", lang))")
            out.append("- ")
            out.append("")
            out.append("### \(L10n.t("待办事项", "Action Items", lang))")
            out.append("- [ ] ")
        }
        out.append("")

        out.append("## \(L10n.t("按说话人整理记录", "Transcript by Speaker", lang))")
        out.append("")
        if turns.isEmpty {
            out.append(L10n.t("（无可用发言记录）", "(No transcript content)", lang))
        } else {
            for turn in turns {
                let speakerLabel = turn.speaker ?? L10n.t("发言记录", "Transcript", lang)
                if options.includeTimestamps && !turn.startLabel.isEmpty {
                    let span = turn.endLabel.isEmpty || turn.endLabel == turn.startLabel
                        ? turn.startLabel
                        : "\(turn.startLabel) – \(turn.endLabel)"
                    out.append("### \(speakerLabel) · `\(span)`")
                } else {
                    out.append("### \(speakerLabel)")
                }
                out.append("")
                for line in turn.lines {
                    out.append(line)
                }
                out.append("")
            }
        }

        out.append("---")
        out.append(L10n.t("*由 Picktype 导出*", "*Exported by Picktype*", lang))
        out.append("")
        return out.joined(separator: "\n")
    }

    @MainActor
    public static func generateAISummary(
        cues: [SubtitleCue],
        knownSpeakers: [String],
        settings: AppSettings,
        mlxManager: MLXServerManager?
    ) async throws -> String {
        let lang = settings.appLanguage
        let turns = groupTurns(cues: cues, knownSpeakers: knownSpeakers, mergeConsecutive: true)
        var transcript = turns.map { turn in
            let prefix = turn.speaker.map { "[\($0)] " } ?? ""
            return prefix + turn.lines.joined(separator: " ")
        }.joined(separator: "\n")
        if transcript.count > 18_000 {
            transcript = String(transcript.prefix(18_000)) + "\n..."
        }
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "PicktypeMinutes", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L10n.t("字幕内容为空，无法生成摘要。", "Transcript is empty; cannot generate summary.", lang)
            ])
        }

        let summaryPrompt = L10n.t(
            "你是一名严谨的会议纪要助手。请根据下面的会议逐字稿，用简洁的 Markdown 输出三部分：`### 核心议题`、`### 关键结论`、`### 待办事项`（使用 `- [ ]` 复选框，若提到负责人请标注）。不要编造原文未提及的信息。",
            "You are a precise executive assistant. Summarize the following meeting transcript in concise Markdown with three sections: `### Key Topics`, `### Decisions`, and `### Action Items` (using `- [ ]` checkboxes and owner names if mentioned). Do not invent facts.",
            lang
        )

        let apiKey = (KeychainStore.loadAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasBYOK = settings.translationEngine == .customAPI || (!apiKey.isEmpty && mlxManager?.status.isWarm != true)

        if hasBYOK && !apiKey.isEmpty {
            return try await callOpenAICompatibleSummary(
                baseURL: settings.customAPIBaseURL,
                model: settings.customAPIModel,
                apiKey: apiKey,
                systemPrompt: summaryPrompt,
                transcript: transcript
            )
        }

        if let mlxManager {
            let service = TranslationService()
            let opts = TranslationRequestOptions(
                persona: .custom,
                customPersonaPrompt: summaryPrompt,
                glossary: nil,
                mlxModel: ModelResolver.modelArgument(.translateLocal, settings: settings),
                apiBaseURL: settings.customAPIBaseURL,
                apiKey: apiKey,
                apiModel: settings.customAPIModel,
                usePersistentCache: false
            )
            let res = try await service.translate(
                text: transcript,
                targetLang: lang == .en ? .en : .zhHans,
                engine: .localMLX,
                mlxManager: mlxManager,
                options: opts
            )
            return res.translatedText
        }

        throw NSError(domain: "PicktypeMinutes", code: 2, userInfo: [
            NSLocalizedDescriptionKey: L10n.t(
                "尚未配置可用的云端 API Key 或本地大模型，请先在设置中配置后再生成 AI 摘要。",
                "No API key or local model is available. Configure one in Settings before generating an AI summary.",
                lang
            )
        ])
    }

    private static func callOpenAICompatibleSummary(
        baseURL: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        transcript: String
    ) async throws -> String {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString = trimmedBase.hasSuffix("/chat/completions") ? trimmedBase : "\(trimmedBase)/chat/completions"
        guard let url = URL(string: endpointString) else {
            throw NSError(domain: "PicktypeMinutes", code: 3, userInfo: [
                NSLocalizedDescriptionKey: L10n.now("无效的 API 接口地址：\(baseURL)", "Invalid API base URL: \(baseURL)")
            ])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let payload: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? BYOKProviderPreset.deepseek.defaultModel : model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": transcript]
            ],
            "temperature": 0.2
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw NSError(domain: "PicktypeMinutes", code: code, userInfo: [
                NSLocalizedDescriptionKey: L10n.now("摘要接口返回 HTTP \(code)", "Summary API returned HTTP \(code)")
            ])
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw NSError(domain: "PicktypeMinutes", code: 4, userInfo: [
                NSLocalizedDescriptionKey: L10n.now("摘要接口返回格式无效", "Summary API returned invalid payload")
            ])
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
