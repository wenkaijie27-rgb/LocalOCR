import CryptoKit
import Foundation
import NaturalLanguage
import Translation

public enum TranslationError: LocalizedError, Sendable {
    case invalidURL
    case badResponse(String)
    case appleLanguagePackMissing(source: String, target: String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            L10n.now("无效的翻译请求地址", "Invalid translation address")
        case .badResponse(let msg):
            msg
        case .appleLanguagePackMissing(let source, let target):
            L10n.now("Apple 离线翻译尚未下载 \(source) → \(target) 语言包，请在系统设置 → 通用 → 语言与地区 → 翻译语言 中下载，或改用 Google / 云端 AI / 本地 MLX 翻译。", "The Apple offline language pack \(source) → \(target) is not downloaded. Get it in System Settings › General › Language & Region › Translation Languages, or use another translation engine.")
        }
    }
}

private struct BackendTranslatePayload: Encodable {
    let text: String
    let target_lang: String
    let source_lang: String
    let engine: String
    let model: String?
    let glossary: String?
    let persona: String
    let custom_persona_prompt: String?
    let api_base_url: String?
    let api_key: String?
    let api_model: String?
}

private struct BackendTranslateResponse: Decodable {
    let translated_text: String
    let engine_label: String
    let elapsed_ms: Int
}

private struct BackendSRTTranslatePayload: Encodable {
    let srt_path: String
    let out_dir: String?
    let target_lang: String
    let engine: String
    let model: String?
    let mode: String
    let glossary: String?
    let persona: String
    let custom_persona_prompt: String?
    let api_base_url: String?
    let api_key: String?
    let api_model: String?
    let export_srt: Bool
    let export_ass: Bool
}

private struct BackendSRTTranslateResponse: Decodable {
    let output_path: String
    let filename: String
    let outputs: [String]?
}

public struct SubtitleCue: Equatable, Sendable {
    public let index: String
    public let timing: String
    public let text: String

    public init(index: String, timing: String, text: String) {
        self.index = index
        self.timing = timing
        self.text = text
    }
}

private actor TranslationRuntimeCache {
    private var msToken: (token: String, expiresAt: Date)?
    private var textCache: [String: (value: String, engine: String)] = [:]
    private var lruKeys: [String] = []
    private let maxEntries = 1024

    func cachedMicrosoftToken() -> String? {
        guard let item = msToken, Date() < item.expiresAt else { return nil }
        return item.token
    }

    func storeMicrosoftToken(_ token: String) {
        msToken = (token, Date().addingTimeInterval(420))
    }

    func invalidateMicrosoftToken() {
        msToken = nil
    }

    func cachedText(for key: String) -> (value: String, engine: String)? {
        textCache[key]
    }

    func storeText(_ value: String, engine: String, for key: String) {
        if textCache[key] == nil {
            lruKeys.append(key)
        }
        textCache[key] = (value, engine)
        while lruKeys.count > maxEntries {
            let evicted = lruKeys.removeFirst()
            textCache.removeValue(forKey: evicted)
        }
    }
}

public final class TranslationService: Sendable {
    private static let networkSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    public static func withHardTimeout<T: Sendable>(
        seconds: Double,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .milliseconds(max(50, Int(seconds * 1000))))
                throw TranslationError.badResponse(L10n.now(
                    "翻译超时，请检查网络或切换翻译引擎",
                    "Translation timed out; check your network or switch engines"
                ))
            }
            guard let first = try await group.next() else {
                group.cancelAll()
                throw CancellationError()
            }
            group.cancelAll()
            return first
        }
    }

    private let cache = TranslationRuntimeCache()
    private let persistentStore: TranslationMemoryStore

    public init(persistentStore: TranslationMemoryStore = .shared) {
        self.persistentStore = persistentStore
    }

    public func translate(
        text: String,
        targetLang: TranslationLanguage,
        engine: TranslationEngine,
        mlxManager: MLXServerManager? = nil,
        mlxModel: String? = nil,
        glossary: String? = nil,
        options: TranslationRequestOptions = .default
    ) async throws -> TranslationResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TranslationResult(
                translatedText: "",
                engineLabel: engine.shortLabel,
                targetLang: targetLang,
                elapsedMs: 0
            )
        }

        var effOpts = options
        if let g = glossary, !g.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            effOpts.glossary = g
        }
        if let m = mlxModel, !m.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            effOpts.mlxModel = m
        }

        let t0 = CFAbsoluteTimeGetCurrent()
        let modelTag: String
        switch engine {
        case .localMLX: modelTag = effOpts.mlxModel ?? AppSettings.defaultTranslationModel
        case .customAPI: modelTag = effOpts.apiModel
        default: modelTag = ""
        }
        let cacheKey = TranslationMemoryStore.makeKey(
            engine: engine.rawValue,
            modelTag: modelTag,
            targetLang: targetLang.rawValue,
            persona: effOpts.persona.rawValue,
            glossary: effOpts.glossary,
            text: trimmed
        )

        if let hit = await cache.cachedText(for: cacheKey) {
            return TranslationResult(
                translatedText: hit.value,
                engineLabel: hit.engine,
                targetLang: targetLang,
                elapsedMs: elapsedMs(since: t0)
            )
        }

        if effOpts.usePersistentCache, let diskHit = await persistentStore.get(key: cacheKey) {
            let label = defaultEngineLabel(for: engine, modelTag: modelTag)
            await cache.storeText(diskHit, engine: label, for: cacheKey)
            return TranslationResult(
                translatedText: diskHit,
                engineLabel: label,
                targetLang: targetLang,
                elapsedMs: elapsedMs(since: t0)
            )
        }

        let outText: String
        let outEngine: String
        switch engine {
        case .google:
            outText = try await Self.withHardTimeout(seconds: 22) {
                try await self.translateGoogle(text: trimmed, targetLang: targetLang)
            }
            outEngine = "Google"
        case .microsoft:
            do {
                outText = try await Self.withHardTimeout(seconds: 22) {
                    try await self.translateMicrosoft(texts: [trimmed], targetLang: targetLang).first ?? trimmed
                }
                outEngine = "Microsoft"
            } catch {
                outText = try await Self.withHardTimeout(seconds: 22) {
                    try await self.translateGoogle(text: trimmed, targetLang: targetLang)
                }
                outEngine = L10n.now("Google (兜底)", "Google (Fallback)")
            }
        case .appleOffline:
            do {
                outText = try await Self.withHardTimeout(seconds: 22) {
                    try await self.translateAppleOffline(text: trimmed, targetLang: targetLang)
                }
                outEngine = L10n.now("Apple 离线", "Apple Offline")
            } catch {
                if effOpts.fallbackToOnlineOnAppleUnavailable {
                    outText = try await Self.withHardTimeout(seconds: 22) {
                        try await self.translateGoogle(text: trimmed, targetLang: targetLang)
                    }
                    outEngine = "Google (Fallback)"
                } else {
                    throw error
                }
            }
        case .customAPI:
            let optionsSnapshot = effOpts
            outText = try await Self.withHardTimeout(seconds: 45) {
                try await self.translateOpenAICompat(text: trimmed, targetLang: targetLang, options: optionsSnapshot, batchMode: false, hasContext: false)
            }
            let shortModel = effOpts.apiModel.isEmpty ? "AI" : effOpts.apiModel
            outEngine = L10n.now("云端 AI (\(shortModel))", "Online AI (\(shortModel))")
        case .localMLX:
            guard let mlxManager else {
                throw TranslationError.badResponse(L10n.now("本机模型服务还没启动", "The local model service is not running"))
            }
            let baseURL = try await mlxManager.ensureRunning()
            await mlxManager.touchActivity()
            let payload = BackendTranslatePayload(
                text: trimmed,
                target_lang: targetLang.rawValue,
                source_lang: "auto",
                engine: "mlx",
                model: effOpts.mlxModel,
                glossary: effOpts.glossary,
                persona: effOpts.persona.rawValue,
                custom_persona_prompt: effOpts.customPersonaPrompt,
                api_base_url: nil,
                api_key: nil,
                api_model: nil
            )
            var req = URLRequest(url: baseURL.appendingPathComponent("api/translate"))
            BackendAuth.authorize(&req)
            req.httpMethod = "POST"
            req.timeoutInterval = 120
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(payload)

            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let msg = String(data: data, encoding: .utf8) ?? L10n.now("MLX 翻译请求失败", "The MLX translation request failed")
                throw TranslationError.badResponse(msg)
            }
            let decoded = try JSONDecoder().decode(BackendTranslateResponse.self, from: data)
            await mlxManager.touchActivity()
            outText = decoded.translated_text
            outEngine = decoded.engine_label
            await cache.storeText(outText, engine: outEngine, for: cacheKey)
            if effOpts.usePersistentCache {
                await persistentStore.put(key: cacheKey, value: outText)
            }
            return TranslationResult(
                translatedText: outText,
                engineLabel: outEngine,
                targetLang: targetLang,
                elapsedMs: max(decoded.elapsed_ms, elapsedMs(since: t0))
            )
        }

        await cache.storeText(outText, engine: outEngine, for: cacheKey)
        if effOpts.usePersistentCache {
            await persistentStore.put(key: cacheKey, value: outText)
        }
        return TranslationResult(
            translatedText: outText,
            engineLabel: outEngine,
            targetLang: targetLang,
            elapsedMs: elapsedMs(since: t0)
        )
    }

    public func translateSubtitleFile(
        subtitleURL: URL,
        outDir: URL,
        targetLang: TranslationLanguage,
        engine: TranslationEngine,
        mode: SubtitleTranslateMode,
        exportSRT: Bool = true,
        exportASS: Bool = false,
        mlxManager: MLXServerManager? = nil,
        options: TranslationRequestOptions = .default
    ) async throws -> [URL] {
        var effOpts = options
        if effOpts.persona == .general {
            effOpts.persona = .subtitle
        }

        if engine == .localMLX && mode != .none {
            guard let mlxManager else {
                throw TranslationError.badResponse(L10n.now("本机模型服务还没启动", "The local model service is not running"))
            }
            let baseURL = try await mlxManager.ensureRunning()
            await mlxManager.touchActivity()
            let payload = BackendSRTTranslatePayload(
                srt_path: subtitleURL.path,
                out_dir: outDir.path,
                target_lang: targetLang.rawValue,
                engine: "mlx",
                model: effOpts.mlxModel,
                mode: mode.rawValue,
                glossary: effOpts.glossary,
                persona: effOpts.persona.rawValue,
                custom_persona_prompt: effOpts.customPersonaPrompt,
                api_base_url: nil,
                api_key: nil,
                api_model: nil,
                export_srt: exportSRT || !exportASS,
                export_ass: exportASS
            )
            var req = URLRequest(url: baseURL.appendingPathComponent("api/translate_srt"))
            BackendAuth.authorize(&req)
            req.httpMethod = "POST"
            req.timeoutInterval = 300
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(payload)
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let msg = String(data: data, encoding: .utf8) ?? L10n.now("MLX 字幕翻译失败", "MLX subtitle translation failed")
                throw TranslationError.badResponse(msg)
            }
            let decoded = try JSONDecoder().decode(BackendSRTTranslateResponse.self, from: data)
            await mlxManager.touchActivity()
            if let outs = decoded.outputs, !outs.isEmpty {
                return outs.map { URL(fileURLWithPath: $0) }
            }
            return [URL(fileURLWithPath: decoded.output_path)]
        }

        let raw = try String(contentsOf: subtitleURL, encoding: .utf8)
        let cues = Self.parseSubtitleCues(raw, fileExtension: subtitleURL.pathExtension)
        guard !cues.isEmpty else {
            throw TranslationError.badResponse(L10n.now("字幕时间轴为空，无法翻译", "The subtitles have no lines to translate"))
        }

        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let stem = subtitleURL.deletingPathExtension().lastPathComponent

        if mode == .none {
            var noneOutputs: [URL] = []
            if exportASS {
                let assURL = Self.safeOutputURL(in: outDir, stem: stem, suffix: ".ass")
                try Self.writeASSFile(cues: cues, translations: nil, to: assURL, mode: .none)
                noneOutputs.append(assURL)
            }
            if exportSRT && subtitleURL.pathExtension.lowercased() != "srt" {
                let srtURL = Self.safeOutputURL(in: outDir, stem: stem, suffix: ".srt")
                let body = cues.map { "\($0.index)\n\($0.timing)\n\($0.text)" }.joined(separator: "\n\n") + "\n"
                try body.write(to: srtURL, atomically: true, encoding: .utf8)
                noneOutputs.append(srtURL)
            }
            return noneOutputs
        }

        let translatedTexts = try await translateBatchNative(
            cues.map(\.text),
            targetLang: targetLang,
            engine: engine,
            options: effOpts
        )

        let suffixBase = mode == .bilingual ? "_bilingual" : "_\(targetLang.rawValue)"
        var outputs: [URL] = []

        if exportSRT || !exportASS {
            var blocks: [String] = []
            for (cue, tr) in zip(cues, translatedTexts) {
                let body: String
                switch mode {
                case .none:
                    body = cue.text
                case .translatedOnly:
                    body = tr
                case .bilingual:
                    // Strict order: Original on top, Translation below
                    body = cue.text.isEmpty ? tr : "\(cue.text)\n\(tr)"
                }
                blocks.append("\(cue.index)\n\(cue.timing)\n\(body)")
            }
            let srtDest = Self.safeOutputURL(in: outDir, stem: stem, suffix: "\(suffixBase).srt")
            try (blocks.joined(separator: "\n\n") + "\n").write(to: srtDest, atomically: true, encoding: .utf8)
            outputs.append(srtDest)
        }

        if exportASS {
            let assDest = Self.safeOutputURL(in: outDir, stem: stem, suffix: "\(suffixBase).ass")
            try Self.writeASSFile(cues: cues, translations: translatedTexts, to: assDest, mode: mode)
            outputs.append(assDest)
        }

        return outputs
    }

    public func translateSRTFile(
        srtURL: URL,
        outDir: URL,
        targetLang: TranslationLanguage,
        engine: TranslationEngine,
        mode: SubtitleTranslateMode,
        mlxManager: MLXServerManager? = nil,
        mlxModel: String? = nil,
        glossary: String? = nil
    ) async throws -> URL {
        var opts = TranslationRequestOptions.default
        opts.mlxModel = mlxModel
        opts.glossary = glossary
        let outs = try await translateSubtitleFile(
            subtitleURL: srtURL,
            outDir: outDir,
            targetLang: targetLang,
            engine: engine,
            mode: mode,
            exportSRT: true,
            exportASS: false,
            mlxManager: mlxManager,
            options: opts
        )
        return outs[0]
    }

    public static func safeOutputURL(
        in directory: URL,
        stem: String,
        suffix: String,
        maxFilenameBytes: Int = 240
    ) -> URL {
        let rawName = "\(stem)\(suffix)"
        if rawName.utf8.count <= maxFilenameBytes {
            return directory.appendingPathComponent(rawName)
        }
        let digest = Insecure.SHA1.hash(data: Data(stem.utf8))
            .prefix(3)
            .map { String(format: "%02x", $0) }
            .joined()
        let tail = "_\(digest)\(suffix)"
        let budget = max(16, maxFilenameBytes - tail.utf8.count)
        var acc = ""
        var usedBytes = 0
        for ch in stem {
            let b = String(ch).utf8.count
            if usedBytes + b > budget { break }
            acc.append(ch)
            usedBytes += b
        }
        let cleaned = acc.trimmingCharacters(in: CharacterSet(charactersIn: " ._-"))
        let base = cleaned.isEmpty ? "output" : cleaned
        return directory.appendingPathComponent("\(base)\(tail)")
    }

    // MARK: - Batch Translation

    private func translateBatchNative(
        _ texts: [String],
        targetLang: TranslationLanguage,
        engine: TranslationEngine,
        options: TranslationRequestOptions
    ) async throws -> [String] {
        guard !texts.isEmpty else { return [] }
        if engine == .customAPI {
            return try await translateOpenAICompatBatchWithContext(texts, targetLang: targetLang, options: options)
        }
        if engine == .microsoft {
            do {
                return try await translateMicrosoft(texts: texts, targetLang: targetLang)
            } catch {
                // Fall back to Google if Microsoft Edge token fails
            }
        }
        if engine == .appleOffline {
            return try await translateAppleOfflineBatch(texts, targetLang: targetLang)
        }

        var result = texts
        var batchChunks: [[(index: Int, text: String)]] = []
        var curChunk: [(index: Int, text: String)] = []
        var accLen = 0

        for (i, txt) in texts.enumerated() {
            let trimmed = txt.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if (accLen + trimmed.count + 12 > 2200 || curChunk.count >= 35) && !curChunk.isEmpty {
                batchChunks.append(curChunk)
                curChunk = []
                accLen = 0
            }
            curChunk.append((i, trimmed))
            accLen += trimmed.count + 12
        }
        if !curChunk.isEmpty {
            batchChunks.append(curChunk)
        }

        if batchChunks.isEmpty { return result }

        let targetCopy = targetLang
        try await withThrowingTaskGroup(of: [(Int, String)].self) { group in
            var nextIdx = 0
            let maxConcurrency = min(4, batchChunks.count)
            for _ in 0..<maxConcurrency {
                let chunk = batchChunks[nextIdx]
                nextIdx += 1
                group.addTask {
                    try await self.translateGooglePackedSlice(chunk, targetLang: targetCopy)
                }
            }
            while let translatedSlice = try await group.next() {
                for (origIdx, trVal) in translatedSlice {
                    result[origIdx] = trVal
                }
                if nextIdx < batchChunks.count {
                    let chunk = batchChunks[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        try await self.translateGooglePackedSlice(chunk, targetLang: targetCopy)
                    }
                }
            }
        }
        return result
    }

    // MARK: - L4 BYOK OpenAI-Compatible Client

    private func translateOpenAICompat(
        text: String,
        targetLang: TranslationLanguage,
        options: TranslationRequestOptions,
        batchMode: Bool,
        hasContext: Bool
    ) async throws -> String {
        let rawBase = options.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let effectiveBase = rawBase.isEmpty ? BYOKProviderPreset.deepseek.defaultBaseURL : rawBase
        let endpointStr = effectiveBase.hasSuffix("/chat/completions") ? effectiveBase : "\(effectiveBase)/chat/completions"
        guard let url = URL(string: endpointStr) else {
            throw TranslationError.invalidURL
        }

        let host = url.host?.lowercased() ?? ""
        let isLoopback = host == "127.0.0.1" || host == "localhost" || host == "::1"
        let apiKey = options.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if apiKey.isEmpty && !isLoopback {
            throw TranslationError.badResponse(L10n.now("尚未配置云端 AI API Key，请前往 设置 → 翻译引擎 填写。", "No API key yet. Enter one in Settings › Translation engine."))
        }

        let modelName = options.apiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let effModel = modelName.isEmpty ? BYOKProviderPreset.deepseek.defaultModel : modelName

        let sysPrompt = options.persona.systemPrompt(customPrompt: options.customPersonaPrompt)
        var userLines: [String] = [
            "Translate the following content into natural, accurate \(targetLang.englishName).",
            "Preserve all Markdown formatting, tables, LaTeX math, punctuation structure, and line breaks.",
            "Output ONLY the translation with zero explanations, no notes, and no surrounding quotes.",
        ]
        if batchMode {
            userLines.append("Output one line per target item keeping the exact [N] numbered marker prefix 1-to-1.")
        }
        if hasContext {
            userLines.append("Use [PREV_CONTEXT] and [NEXT_CONTEXT] strictly as read-only plot/dialogue reference; do NOT translate or output lines from context blocks.")
        }
        if let g = options.glossary?.trimmingCharacters(in: .whitespacesAndNewlines), !g.isEmpty {
            userLines.append("Preferred terminology / glossary (follow strictly): \(String(g.prefix(1200)))")
        }
        userLines.append("")
        userLines.append(text)
        let userPrompt = userLines.joined(separator: "\n")

        let bodyObj: [String: Any] = [
            "model": effModel,
            "messages": [
                ["role": "system", "content": sysPrompt],
                ["role": "user", "content": userPrompt],
            ],
            "temperature": 0.2,
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)

        for attempt in 0..<3 {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 45
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !apiKey.isEmpty {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            req.httpBody = bodyData

            let (data, resp) = try await Self.networkSession.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw TranslationError.badResponse(L10n.now("云端 AI 无效响应", "The online service gave an invalid response"))
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                throw TranslationError.badResponse(L10n.now("云端 AI 鉴权失败 (\(http.statusCode))，请检查 API Key 是否有效。", "The online service rejected the API key (\(http.statusCode)). Check the key."))
            }
            if http.statusCode == 404 {
                throw TranslationError.badResponse(L10n.now("云端 AI 接口或模型不存在 (404): \(effModel)", "The address or model does not exist (404): \(effModel)"))
            }
            if http.statusCode == 429 || http.statusCode >= 500 {
                if attempt < 2 {
                    try await Task.sleep(for: .milliseconds(450 * (attempt + 1)))
                    continue
                }
                throw TranslationError.badResponse(L10n.now("云端 AI 服务繁忙 (HTTP \(http.statusCode))", "The online service is busy (HTTP \(http.statusCode))"))
            }
            guard (200...299).contains(http.statusCode) else {
                let errTxt = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
                throw TranslationError.badResponse(L10n.now("云端 AI 请求失败: \(String(errTxt.prefix(160)))", "The online request failed: \(String(errTxt.prefix(160)))"))
            }

            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let message = first["message"] as? [String: Any],
                  let content = message["content"] as? String else {
                throw TranslationError.badResponse(L10n.now("云端 AI 响应格式无法解析", "The online service's answer could not be read"))
            }
            return Self.stripThinkTags(content)
        }
        throw TranslationError.badResponse(L10n.now("云端 AI 请求重试后仍失败", "The online request failed after retrying"))
    }

    private func translateOpenAICompatBatchWithContext(
        _ texts: [String],
        targetLang: TranslationLanguage,
        options: TranslationRequestOptions
    ) async throws -> [String] {
        var result = texts
        let nonEmptyIndices = texts.enumerated().compactMap { $0.element.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0.offset }
        guard !nonEmptyIndices.isEmpty else { return result }

        let chunkSize = 15
        var windows: [[Int]] = []
        for start in stride(from: 0, to: nonEmptyIndices.count, by: chunkSize) {
            windows.append(Array(nonEmptyIndices[start..<min(nonEmptyIndices.count, start + chunkSize)]))
        }

        let store = self.persistentStore
        try await withThrowingTaskGroup(of: [(Int, String)].self) { group in
            var nextWin = 0
            let maxWorkers = min(3, windows.count)

            func enqueue(_ win: [Int]) {
                group.addTask {
                    var cachedHits: [Int: String] = [:]
                    var allHit = true
                    for origIdx in win {
                        let norm = texts[origIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                        let key = TranslationMemoryStore.makeKey(
                            engine: TranslationEngine.customAPI.rawValue,
                            modelTag: options.apiModel,
                            targetLang: targetLang.rawValue,
                            persona: options.persona.rawValue,
                            glossary: options.glossary,
                            text: norm
                        )
                        if options.usePersistentCache, let val = await store.get(key: key) {
                            cachedHits[origIdx] = val
                        } else {
                            allHit = false
                        }
                    }
                    if allHit {
                        return win.map { ($0, cachedHits[$0] ?? texts[$0]) }
                    }

                    let firstI = win[0]
                    let lastI = win[win.count - 1]
                    let prevCtx = (max(0, firstI - 3)..<firstI)
                        .map { texts[$0].trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ") }
                        .filter { !$0.isEmpty }
                    let nextCtx = ((lastI + 1)..<min(texts.count, lastI + 3))
                        .map { texts[$0].trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ") }
                        .filter { !$0.isEmpty }
                    let hasCtx = !prevCtx.isEmpty || !nextCtx.isEmpty

                    var sections: [String] = []
                    if !prevCtx.isEmpty {
                        sections.append("[PREV_CONTEXT]\n" + prevCtx.joined(separator: "\n") + "\n[/PREV_CONTEXT]")
                    }
                    let targets = win.enumerated().map { pos, idx in
                        "[\(pos + 1)] " + texts[idx].trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
                    }.joined(separator: "\n")
                    sections.append(targets)
                    if !nextCtx.isEmpty {
                        sections.append("[NEXT_CONTEXT]\n" + nextCtx.joined(separator: "\n") + "\n[/NEXT_CONTEXT]")
                    }

                    let raw = try await self.translateOpenAICompat(
                        text: sections.joined(separator: "\n\n"),
                        targetLang: targetLang,
                        options: options,
                        batchMode: true,
                        hasContext: hasCtx
                    )
                    let parsed = Self.parseBracketNumberedLines(raw)
                    var pairs: [(Int, String)] = []
                    for (pos, origIdx) in win.enumerated() {
                        if let hit = cachedHits[origIdx] {
                            pairs.append((origIdx, hit))
                            continue
                        }
                        let norm = texts[origIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                        let tr: String
                        if let parsedVal = parsed[pos + 1], !parsedVal.isEmpty {
                            tr = parsedVal
                        } else {
                            tr = try await self.translateOpenAICompat(
                                text: norm,
                                targetLang: targetLang,
                                options: options,
                                batchMode: false,
                                hasContext: false
                            )
                        }
                        if options.usePersistentCache {
                            let key = TranslationMemoryStore.makeKey(
                                engine: TranslationEngine.customAPI.rawValue,
                                modelTag: options.apiModel,
                                targetLang: targetLang.rawValue,
                                persona: options.persona.rawValue,
                                glossary: options.glossary,
                                text: norm
                            )
                            await store.put(key: key, value: tr)
                        }
                        pairs.append((origIdx, tr))
                    }
                    return pairs
                }
            }

            for _ in 0..<maxWorkers {
                enqueue(windows[nextWin])
                nextWin += 1
            }
            while let pairs = try await group.next() {
                for (idx, tr) in pairs {
                    result[idx] = tr
                }
                if nextWin < windows.count {
                    enqueue(windows[nextWin])
                    nextWin += 1
                }
            }
        }
        return result
    }

    // MARK: - Google / Microsoft / Apple Offline

    private func translateGooglePackedSlice(
        _ slice: [(index: Int, text: String)],
        targetLang: TranslationLanguage
    ) async throws -> [(Int, String)] {
        if slice.count == 1 {
            let single = try await translateGoogle(text: slice[0].text, targetLang: targetLang)
            return [(slice[0].index, single)]
        }
        let joined = slice.enumerated().map { idx, item in "⟦\(idx)⟧\n\(item.text)" }.joined(separator: "\n")
        let tr = try await translateGoogle(text: joined, targetLang: targetLang)
        let parsed = Self.parseNumberedSegments(tr, expectedCount: slice.count)
        if parsed.count == slice.count {
            return slice.enumerated().map { pos, item in (item.index, parsed[pos] ?? item.text) }
        }
        var out: [(Int, String)] = []
        out.reserveCapacity(slice.count)
        for (pos, item) in slice.enumerated() {
            if let hit = parsed[pos] {
                out.append((item.index, hit))
            } else {
                let single = try await translateGoogle(text: item.text, targetLang: targetLang)
                out.append((item.index, single))
            }
        }
        return out
    }

    private static func parseNumberedSegments(_ raw: String, expectedCount: Int) -> [Int: String] {
        guard let regex = try? NSRegularExpression(pattern: "⟦\\s*(\\d+)\\s*⟧") else { return [:] }
        let nsRaw = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: nsRaw.length))
        guard !matches.isEmpty else { return [:] }
        var dict: [Int: String] = [:]
        for (i, m) in matches.enumerated() {
            let numStr = nsRaw.substring(with: m.range(at: 1))
            guard let slot = Int(numStr), slot >= 0, slot < expectedCount else { continue }
            let start = m.range.location + m.range.length
            let end = (i + 1 < matches.count) ? matches[i + 1].range.location : nsRaw.length
            guard end >= start else { continue }
            let seg = nsRaw.substring(with: NSRange(location: start, length: end - start))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !seg.isEmpty {
                dict[slot] = seg
            }
        }
        return dict
    }

    private static func parseBracketNumberedLines(_ raw: String) -> [Int: String] {
        guard let regex = try? NSRegularExpression(pattern: #"^\s*\[(\d+)\]\s*(.+)$"#, options: [.anchorsMatchLines]) else {
            return [:]
        }
        let nsRaw = raw as NSString
        var out: [Int: String] = [:]
        for m in regex.matches(in: raw, range: NSRange(location: 0, length: nsRaw.length)) {
            guard m.numberOfRanges >= 3,
                  let idx = Int(nsRaw.substring(with: m.range(at: 1))) else { continue }
            let txt = nsRaw.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !txt.isEmpty { out[idx] = txt }
        }
        return out
    }

    private static func stripThinkTags(_ raw: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<think>.*?</think>"#, options: [.dotMatchesLineSeparators]) else {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let range = NSRange(location: 0, length: (raw as NSString).length)
        return regex.stringByReplacingMatches(in: raw, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let browserUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    public static func formURLEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    public static func parseGoogleSingleResponse(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let sentences = json.first as? [Any] else {
            return nil
        }
        let joined = sentences.compactMap { seg -> String? in
            guard let arr = seg as? [Any], let first = arr.first as? String else { return nil }
            return first
        }.joined()
        return joined.isEmpty ? nil : joined
    }

    public static func parseGoogleClients5Response(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        if let str = obj as? String, !str.isEmpty {
            return str
        }
        if let arr = obj as? [Any], let first = arr.first {
            if let pair = first as? [Any], let txt = pair.first as? String, !txt.isEmpty {
                return txt
            }
            if let txt = first as? String, !txt.isEmpty {
                return txt
            }
        }
        return nil
    }

    private func translateGoogle(text: String, targetLang: TranslationLanguage) async throws -> String {
        let chunks = Self.chunkText(text, maxChars: 2400)
        if chunks.count == 1 {
            return try await translateGoogleSingleChunk(chunks[0], targetLang: targetLang)
        }
        var outputs = [String](repeating: "", count: chunks.count)
        try await withThrowingTaskGroup(of: (Int, String).self) { group in
            var nextIdx = 0
            let maxConcurrency = min(2, chunks.count)
            for _ in 0..<maxConcurrency {
                let idx = nextIdx
                let chunk = chunks[idx]
                nextIdx += 1
                group.addTask {
                    let tr = try await self.translateGoogleSingleChunk(chunk, targetLang: targetLang)
                    return (idx, tr)
                }
            }
            for try await (idx, tr) in group {
                outputs[idx] = tr
                if nextIdx < chunks.count {
                    let nIdx = nextIdx
                    let nChunk = chunks[nIdx]
                    nextIdx += 1
                    group.addTask {
                        let nTr = try await self.translateGoogleSingleChunk(nChunk, targetLang: targetLang)
                        return (nIdx, nTr)
                    }
                }
            }
        }
        return outputs.joined()
    }

    private func translateGoogleSingleChunk(_ chunk: String, targetLang: TranslationLanguage) async throws -> String {
        let bodyData = Data("q=\(Self.formURLEncode(chunk))".utf8)
        let endpoints: [(label: String, url: String, isClients5: Bool)] = [
            ("googleapis-gtx", "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=\(targetLang.googleCode)&dt=t", false),
            ("clients5-chrome-ex", "https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=auto&tl=\(targetLang.googleCode)", true),
            ("googleapis-gtx-retry", "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=\(targetLang.googleCode)&dt=t", false),
        ]
        var lastDetail = "unknown error"
        for (attempt, endpoint) in endpoints.enumerated() {
            if attempt == 1 {
                try? await Task.sleep(for: .milliseconds(350))
            } else if attempt >= 2 {
                try? await Task.sleep(for: .milliseconds(800))
            }
            guard let url = URL(string: endpoint.url) else { throw TranslationError.invalidURL }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 15
            req.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            req.httpBody = bodyData

            do {
                let (data, resp) = try await Self.networkSession.data(for: req)
                guard let http = resp as? HTTPURLResponse else {
                    lastDetail = "\(endpoint.label): non-HTTP response"
                    continue
                }
                guard (200...299).contains(http.statusCode) else {
                    lastDetail = "\(endpoint.label): HTTP \(http.statusCode)"
                    continue
                }
                if endpoint.isClients5, let parsed = Self.parseGoogleClients5Response(data) {
                    return parsed
                }
                if !endpoint.isClients5, let parsed = Self.parseGoogleSingleResponse(data) {
                    return parsed
                }
                lastDetail = "\(endpoint.label): empty or unparseable response"
            } catch {
                lastDetail = "\(endpoint.label): \(error.localizedDescription)"
            }
        }
        DiagnosticSessionStore.shared.record(
            level: .warning,
            domain: .translationAndComic,
            source: "GoogleTranslate",
            message: "Google translation failed across all endpoints",
            detail: lastDetail
        )
        throw TranslationError.badResponse(L10n.now(
            "Google 翻译请求失败（\(lastDetail)）",
            "Google translation failed (\(lastDetail))"
        ))
    }

    private func fetchMicrosoftToken(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let cachedTok = await cache.cachedMicrosoftToken() {
            return cachedTok
        }
        guard let authURL = URL(string: "https://edge.microsoft.com/translate/auth") else {
            throw TranslationError.invalidURL
        }
        var authReq = URLRequest(url: authURL)
        authReq.timeoutInterval = 12
        authReq.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (tokData, tokResp) = try await Self.networkSession.data(for: authReq)
        guard let tokHTTP = tokResp as? HTTPURLResponse,
              (200...299).contains(tokHTTP.statusCode),
              let token = String(data: tokData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              token.count > 20 else {
            throw TranslationError.badResponse(L10n.now("微软翻译授权失败", "Microsoft translation refused access"))
        }
        await cache.storeMicrosoftToken(token)
        return token
    }

    private func translateMicrosoft(texts: [String], targetLang: TranslationLanguage) async throws -> [String] {
        var token = try await fetchMicrosoftToken(forceRefresh: false)

        var comps = URLComponents(string: "https://api-edge.cognitive.microsofttranslator.com/translate")
        comps?.queryItems = [
            URLQueryItem(name: "api-version", value: "3.0"),
            URLQueryItem(name: "to", value: targetLang.microsoftCode),
        ]
        guard let apiURL = comps?.url else { throw TranslationError.invalidURL }

        var allResults: [String] = []
        for start in stride(from: 0, to: texts.count, by: 35) {
            let slice = Array(texts[start..<min(texts.count, start + 35)])
            let bodyObj = slice.map { ["Text": $0] }
            let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)

            var didRetry = false
            while true {
                var req = URLRequest(url: apiURL)
                req.httpMethod = "POST"
                req.timeoutInterval = 15
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
                req.httpBody = bodyData

                let (data, resp) = try await Self.networkSession.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode == 401, !didRetry {
                    didRetry = true
                    await cache.invalidateMicrosoftToken()
                    token = try await fetchMicrosoftToken(forceRefresh: true)
                    continue
                }
                guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    throw TranslationError.badResponse(L10n.now("微软翻译接口响应异常", "Microsoft translation gave an unexpected response"))
                }
                guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                    throw TranslationError.badResponse(L10n.now("微软翻译响应解析失败", "Microsoft translation's answer could not be read"))
                }
                for (item, orig) in zip(arr, slice) {
                    if let translations = item["translations"] as? [[String: Any]],
                       let first = translations.first,
                       let text = first["text"] as? String {
                        allResults.append(text)
                    } else {
                        allResults.append(orig)
                    }
                }
                break
            }
        }
        return allResults
    }

    private func translateAppleOfflineBatch(
        _ texts: [String],
        targetLang: TranslationLanguage
    ) async throws -> [String] {
        let nonEmpty = texts.enumerated().compactMap { idx, str -> (Int, String)? in
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : (idx, trimmed)
        }
        guard !nonEmpty.isEmpty else { return texts }

        let sample = nonEmpty.prefix(8).map(\.1).joined(separator: "\n")
        let sourceLang = Self.detectSourceLanguage(for: sample, targetLang: targetLang)
        let targetLocale = Locale.Language(identifier: targetLang.appleIdentifier)
        if sourceLang.minimalIdentifier == targetLocale.minimalIdentifier {
            return texts
        }
        let availability = LanguageAvailability()
        let status = await availability.status(from: sourceLang, to: targetLocale)
        guard case .installed = status else {
            throw TranslationError.appleLanguagePackMissing(
                source: sourceLang.minimalIdentifier,
                target: targetLang.displayName
            )
        }

        let session = TranslationSession(installedSource: sourceLang, target: targetLocale)
        let requests = nonEmpty.map { TranslationSession.Request(sourceText: $0.1, clientIdentifier: "\($0.0)") }
        let responses = try await session.translations(from: requests)
        var out = texts
        for (pair, resp) in zip(nonEmpty, responses) {
            out[pair.0] = resp.targetText
        }
        return out
    }

    private func translateAppleOffline(text: String, targetLang: TranslationLanguage) async throws -> String {
        let sourceLang = Self.detectSourceLanguage(for: text, targetLang: targetLang)
        let targetLocale = Locale.Language(identifier: targetLang.appleIdentifier)
        if sourceLang.minimalIdentifier == targetLocale.minimalIdentifier {
            return text
        }
        let availability = LanguageAvailability()
        let status = await availability.status(from: sourceLang, to: targetLocale)
        switch status {
        case .installed:
            let session = TranslationSession(installedSource: sourceLang, target: targetLocale)
            let response = try await session.translate(text)
            return response.targetText
        case .supported, .unsupported:
            throw TranslationError.appleLanguagePackMissing(
                source: sourceLang.minimalIdentifier,
                target: targetLang.displayName
            )
        @unknown default:
            throw TranslationError.appleLanguagePackMissing(
                source: sourceLang.minimalIdentifier,
                target: targetLang.displayName
            )
        }
    }

    private static func detectSourceLanguage(for text: String, targetLang: TranslationLanguage) -> Locale.Language {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        if let dominant = recognizer.dominantLanguage {
            switch dominant {
            case .japanese: return Locale.Language(identifier: "ja")
            case .korean: return Locale.Language(identifier: "ko")
            case .simplifiedChinese: return Locale.Language(identifier: "zh-Hans")
            case .traditionalChinese: return Locale.Language(identifier: "zh-Hant")
            case .english: return Locale.Language(identifier: "en")
            case .french: return Locale.Language(identifier: "fr")
            case .german: return Locale.Language(identifier: "de")
            default: break
            }
        }
        if VerticalTextLayout.containsJapaneseKana(text) {
            return Locale.Language(identifier: "ja")
        }
        return targetLang == .en ? Locale.Language(identifier: "zh-Hans") : Locale.Language(identifier: "en")
    }

    private static func chunkText(_ text: String, maxChars: Int) -> [String] {
        guard text.count > maxChars else { return [text] }
        var chunks: [String] = []
        var cur = ""
        for line in text.components(separatedBy: .newlines) {
            let piece = cur.isEmpty ? line : "\n" + line
            if cur.count + piece.count > maxChars && !cur.isEmpty {
                chunks.append(cur)
                cur = line
            } else {
                cur += piece
            }
        }
        if !cur.isEmpty { chunks.append(cur) }
        return chunks
    }

    // MARK: - Subtitle Parsers & ASS Dual-Style Writer

    public static func parseSubtitleCues(_ raw: String, fileExtension: String = "srt") -> [SubtitleCue] {
        switch fileExtension.lowercased() {
        case "vtt":
            return parseVTT(raw)
        case "ass":
            return parseASS(raw)
        default:
            return parseSRT(raw)
        }
    }

    private static func parseSRT(_ raw: String) -> [SubtitleCue] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [SubtitleCue] = []
        for block in blocks {
            let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lines = trimmed.components(separatedBy: "\n")
            if lines.count >= 2 && lines[1].contains("-->") {
                cues.append(SubtitleCue(
                    index: lines[0].trimmingCharacters(in: .whitespaces),
                    timing: lines[1].trimmingCharacters(in: .whitespaces),
                    text: lines.dropFirst(2).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                ))
            } else if lines[0].contains("-->") {
                cues.append(SubtitleCue(
                    index: "\(cues.count + 1)",
                    timing: lines[0].trimmingCharacters(in: .whitespaces),
                    text: lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                ))
            }
        }
        return cues
    }

    private static func parseVTT(_ raw: String) -> [SubtitleCue] {
        var norm = raw.replacingOccurrences(of: "\r\n", with: "\n")
        if let range = norm.range(of: "WEBVTT", options: [.caseInsensitive]) {
            if let nl = norm[range.upperBound...].firstIndex(of: "\n") {
                norm = String(norm[norm.index(after: nl)...])
            }
        }
        var cues: [SubtitleCue] = []
        for block in norm.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard let first = lines.first, !first.hasPrefix("NOTE"), !first.hasPrefix("STYLE") else { continue }
            guard let tIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[tIdx].components(separatedBy: "-->").map { p -> String in
                let tok = p.trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? ""
                let comma = tok.replacingOccurrences(of: ".", with: ",")
                return comma.filter { $0 == ":" }.count == 1 ? "00:\(comma)" : comma
            }
            guard parts.count == 2 else { continue }
            let body = lines.dropFirst(tIdx + 1)
                .map { $0.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                cues.append(SubtitleCue(index: "\(cues.count + 1)", timing: "\(parts[0]) --> \(parts[1])", text: body))
            }
        }
        return cues
    }

    private static func parseASS(_ raw: String) -> [SubtitleCue] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        var cues: [SubtitleCue] = []
        for line in normalized.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("Dialogue:") else { continue }
            let payload = String(trimmed.dropFirst("Dialogue:".count)).trimmingCharacters(in: .whitespaces)
            let parts = splitMax(payload, separator: ",", maxSplits: 9)
            guard parts.count >= 10 else { continue }
            let start = assTimeToSRT(parts[1])
            let end = assTimeToSRT(parts[2])
            let textRaw = parts[9]
                .replacingOccurrences(of: "\\N", with: "\n")
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !textRaw.isEmpty {
                cues.append(SubtitleCue(index: "\(cues.count + 1)", timing: "\(start) --> \(end)", text: textRaw))
            }
        }
        return cues
    }

    public static func writeASSFile(
        cues: [SubtitleCue],
        translations: [String]?,
        to outURL: URL,
        mode: SubtitleTranslateMode
    ) throws {
        let header = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1920
        PlayResY: 1080
        ScaledBorderAndShadow: yes
        WrapStyle: 0

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Translation,PingFang SC,54,&H00FFFFFF,&H000000FF,&H00141414,&H80000000,-1,0,0,0,100,100,0,0,1,2.6,1.2,2,48,48,46,1
        Style: Original,PingFang SC,38,&H28E6ECF5,&H000000FF,&H00181818,&H80000000,0,0,0,0,100,100,0,0,1,1.8,0.8,2,48,48,46,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        """
        var lines: [String] = []
        let trSeq = translations ?? cues.map(\.text)
        for (cue, tr) in zip(cues, trSeq) {
            let parts = cue.timing.components(separatedBy: "-->").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            let startASS = srtTimeToASS(parts[0])
            let endASS = srtTimeToASS(parts[1])
            let origEsc = cue.text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: "\\N")
            let trEsc = tr.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: "\\N")

            let field: String
            if mode == .none || translations == nil {
                field = "{\\rOriginal}\(origEsc)"
            } else if mode == .translatedOnly {
                field = "{\\rTranslation}\(trEsc)"
            } else {
                // Strict order: Original on top, Translation below
                field = origEsc.isEmpty ? "{\\rTranslation}\(trEsc)" : "{\\rOriginal}\(origEsc)\\N{\\rTranslation}\(trEsc)"
            }
            lines.append("Dialogue: 0,\(startASS),\(endASS),Translation,,0,0,0,,\(field)")
        }
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (header + "\n" + lines.joined(separator: "\n") + "\n").write(to: outURL, atomically: true, encoding: .utf8)
    }

    private static func assTimeToSRT(_ t: String) -> String {
        let comps = t.trimmingCharacters(in: .whitespaces).components(separatedBy: ":")
        guard comps.count == 3, let h = Int(comps[0]), let m = Int(comps[1]) else { return "00:00:00,000" }
        let secParts = comps[2].replacingOccurrences(of: ",", with: ".").components(separatedBy: ".")
        let s = Int(secParts[0]) ?? 0
        let csStr = secParts.count > 1 ? secParts[1] : "0"
        let cs = Int(csStr) ?? 0
        let ms = csStr.count == 2 ? cs * 10 : (csStr.count == 1 ? cs * 100 : Int(csStr.prefix(3)) ?? 0)
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, min(999, ms))
    }

    private static func srtTimeToASS(_ t: String) -> String {
        let comps = t.trimmingCharacters(in: .whitespaces).components(separatedBy: ":")
        guard comps.count == 3, let h = Int(comps[0]), let m = Int(comps[1]) else { return "0:00:00.00" }
        let secParts = comps[2].replacingOccurrences(of: ",", with: ".").components(separatedBy: ".")
        let s = Int(secParts[0]) ?? 0
        let msRaw = (secParts.count > 1 ? secParts[1] : "0").padding(toLength: 3, withPad: "0", startingAt: 0)
        let ms = Int(msRaw.prefix(3)) ?? 0
        let cs = min(99, Int((Double(ms) / 10.0).rounded()))
        return String(format: "%d:%02d:%02d.%02d", h, m, s, cs)
    }

    private static func splitMax(_ text: String, separator: Character, maxSplits: Int) -> [String] {
        var result: [String] = []
        var current = ""
        var splits = 0
        for ch in text {
            if ch == separator && splits < maxSplits {
                result.append(current)
                current = ""
                splits += 1
            } else {
                current.append(ch)
            }
        }
        result.append(current)
        return result
    }

    private func defaultEngineLabel(for engine: TranslationEngine, modelTag: String) -> String {
        switch engine {
        case .google: "Google"
        case .microsoft: "Microsoft"
        case .appleOffline: L10n.now("Apple 离线", "Apple Offline")
        case .localMLX: "MLX (\(URL(fileURLWithPath: modelTag).lastPathComponent))"
        case .customAPI: L10n.now("云端 AI (\(modelTag))", "Online AI (\(modelTag))")
        }
    }

    private func elapsedMs(since start: CFAbsoluteTime) -> Int {
        max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
    }
}

private extension TranslationLanguage {
    var englishName: String {
        switch self {
        case .zhHans: "Simplified Chinese"
        case .zhHant: "Traditional Chinese"
        case .en: "English"
        case .ja: "Japanese"
        case .ko: "Korean"
        case .fr: "French"
        case .de: "German"
        }
    }
}
