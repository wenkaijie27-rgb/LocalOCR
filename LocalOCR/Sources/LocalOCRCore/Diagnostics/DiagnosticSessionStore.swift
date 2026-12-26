import Foundation

/// Masks API keys, Bearer tokens, passwords, access codes, and sensitive env vars before writing logs or prompts.
public enum SensitiveDataRedactor {
    private nonisolated static let bearerRegex = try? NSRegularExpression(
        pattern: #"(?i)\bBearer\s+[A-Za-z0-9\-._~+/]+=*"#
    )
    private nonisolated static let skKeyRegex = try? NSRegularExpression(
        pattern: #"\bsk-[A-Za-z0-9_\-]{12,}\b"#
    )
    private nonisolated static let kvSecretRegex = try? NSRegularExpression(
        pattern: #"(?i)(["']?(?:api[_-]?key|access[_-]?token|auth[_-]?token|authorization|password|passwd|client[_-]?secret|secret[_-]?key|access[_-]?code|lanAccessCode|LOCALOCR_BACKEND_TOKEN|token)["']?\s*[:=]\s*)(?:\[REDACTED\]|"[^"]*"|'[^']*'|[^\s,;}\]]+)"#
    )
    private nonisolated static let sensitiveEnvSubstrings: [String] = [
        "KEY", "TOKEN", "SECRET", "PASS", "AUTH", "CREDENTIAL", "COOKIE", "ACCESS_CODE", "ACCESSCODE"
    ]
    private nonisolated static let nonSecretTokenEnvSuffixes: [String] = [
        "_MAX_TOKENS", "_DRAFT_TOKENS"
    ]

    public nonisolated static func redact(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var out = text
        if let bearerRegex {
            let range = NSRange(out.startIndex..., in: out)
            out = bearerRegex.stringByReplacingMatches(in: out, range: range, withTemplate: "Bearer [REDACTED]")
        }
        if let skKeyRegex {
            let range = NSRange(out.startIndex..., in: out)
            out = skKeyRegex.stringByReplacingMatches(in: out, range: range, withTemplate: "[REDACTED]")
        }
        if let kvSecretRegex {
            let range = NSRange(out.startIndex..., in: out)
            out = kvSecretRegex.stringByReplacingMatches(in: out, range: range, withTemplate: "$1[REDACTED]")
        }
        return out
    }

    public nonisolated static func redactEnvironment(_ env: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        result.reserveCapacity(env.count)
        for (key, value) in env {
            let upper = key.uppercased()
            let isNonSecretTokenParam = nonSecretTokenEnvSuffixes.contains(where: { upper.hasSuffix($0) })
            if !isNonSecretTokenParam && sensitiveEnvSubstrings.contains(where: { upper.contains($0) }) {
                result[key] = "[REDACTED]"
            } else {
                result[key] = redact(value)
            }
        }
        return result
    }
}

public enum PicktypeFailureDomain: String, CaseIterable, Identifiable, Codable, Sendable {
    case captureAndPermissions
    case ocrAndModels
    case translationAndComic
    case subtitlesAndAudio
    case meetingAndTools
    case uiUpdatesAndLAN

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage, isLite: Bool) -> String {
        if isLite {
            return switch self {
            case .captureAndPermissions: L10n.t("截屏 / 冻屏 / 权限", "Capture / Freeze / Permissions", lang)
            case .ocrAndModels: L10n.t("识别 / Apple Vision", "OCR / Vision", lang)
            case .translationAndComic: L10n.t("翻译 / 语言设置", "Translation", lang)
            case .subtitlesAndAudio: L10n.t("音频与工具", "Audio & Tools", lang)
            case .meetingAndTools: L10n.t("会议 / 转换 / 工具", "Meeting / Convert / Tools", lang)
            case .uiUpdatesAndLAN: L10n.t("界面 / 布局 / 更新", "UI / Layout / Updates", lang)
            }
        }
        switch self {
        case .captureAndPermissions: return L10n.t("截屏 / 冻屏 / 权限", "Capture / Freeze / Permissions", lang)
        case .ocrAndModels: return L10n.t("识别 / 模型 / 显存", "OCR / Models / Memory", lang)
        case .translationAndComic: return L10n.t("翻译 / 漫画 / 擦字", "Translate / Manga / Inpaint", lang)
        case .subtitlesAndAudio: return L10n.t("字幕 / 说话人 / 词库", "Subtitles / Speakers / Lexicon", lang)
        case .meetingAndTools: return L10n.t("会议 / 转换 / 长截屏 / 取色", "Meeting / Convert / Scroll / Color", lang)
        case .uiUpdatesAndLAN: return L10n.t("界面 / 局域网 / 更新", "UI / LAN / Updates", lang)
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        localizedTitle(lang, isLite: false)
    }

    public func shortTitle(_ lang: AppLanguage, isLite: Bool) -> String {
        if isLite {
            return switch self {
            case .captureAndPermissions: L10n.t("截屏与权限", "Capture", lang)
            case .ocrAndModels: L10n.t("识别与 Vision", "OCR & Vision", lang)
            case .translationAndComic: L10n.t("翻译", "Translate", lang)
            case .subtitlesAndAudio: L10n.t("音频", "Audio", lang)
            case .meetingAndTools: L10n.t("会议与工具", "Tools", lang)
            case .uiUpdatesAndLAN: L10n.t("界面与更新", "UI & Updates", lang)
            }
        }
        switch self {
        case .captureAndPermissions: return L10n.t("截屏与权限", "Capture", lang)
        case .ocrAndModels: return L10n.t("识别与模型", "OCR & Models", lang)
        case .translationAndComic: return L10n.t("翻译与漫画", "Translate", lang)
        case .subtitlesAndAudio: return L10n.t("字幕与词库", "Subtitles", lang)
        case .meetingAndTools: return L10n.t("会议与工具", "Tools", lang)
        case .uiUpdatesAndLAN: return L10n.t("界面与更新", "UI & Updates", lang)
        }
    }

    public func shortTitle(_ lang: AppLanguage) -> String {
        shortTitle(lang, isLite: false)
    }

    public var systemImage: String {
        switch self {
        case .captureAndPermissions: "camera.viewfinder"
        case .ocrAndModels: "cpu"
        case .translationAndComic: "character.bubble"
        case .subtitlesAndAudio: "captions.bubble"
        case .meetingAndTools: "waveform.badge.mic"
        case .uiUpdatesAndLAN: "network"
        }
    }

    public nonisolated func relevantSourceFiles(isLite: Bool) -> [String] {
        switch self {
        case .captureAndPermissions:
            return [
                "LocalOCR/Sources/LocalOCRCore/Capture/FrozenScreenCaptureProvider.swift",
                "LocalOCR/Sources/LocalOCRCore/Capture/ScreenCaptureService.swift",
                "LocalOCR/Sources/LocalOCRCore/HotKey/HotKeyManager.swift",
                isLite ? "LocalOCR/Sources/LocalOCRLite/LiteState.swift" : "LocalOCR/Sources/LocalOCRCore/Coordinator/OCRCoordinator.swift"
            ]
        case .ocrAndModels:
            if isLite {
                return [
                    "LocalOCR/Sources/LocalOCRCore/Vision/VisionOCREngine.swift",
                    "LocalOCR/Sources/LocalOCRLite/LiteState.swift"
                ]
            }
            return [
                "ocr_server.py",
                "mlx_memory.py",
                "LocalOCR/Sources/LocalOCRCore/MLX/MLXServerManager.swift",
                "LocalOCR/Sources/LocalOCRCore/Vision/VisionOCREngine.swift"
            ]
        case .translationAndComic:
            if isLite {
                return [
                    "LocalOCR/Sources/LocalOCRCore/Translation/TranslationService.swift",
                    "LocalOCR/Sources/LocalOCRLite/LiteState.swift"
                ]
            }
            return [
                "translator.py",
                "comic_translator.py",
                "onnx_inpaint.py",
                "LocalOCR/Sources/LocalOCRCore/Translation/TranslationService.swift"
            ]
        case .subtitlesAndAudio:
            return [
                "speech_worker.py",
                "subtitle_worker.py",
                "LocalOCR/Sources/LocalOCRCore/Subtitle/SubtitleManager.swift",
                "LocalOCR/Sources/LocalOCRCore/Subtitle/SpeakerDiarizer.swift"
            ]
        case .meetingAndTools:
            return [
                "LocalOCR/Sources/LocalOCRCore/Tools/MeetingRecorderService.swift",
                "LocalOCR/Sources/LocalOCRCore/Tools/ScreenColorPickerService.swift",
                "LocalOCR/Sources/LocalOCRCore/UI/ScrollCaptureController.swift"
            ]
        case .uiUpdatesAndLAN:
            return [
                "LocalOCR/Sources/LocalOCRCore/Update/AppUpdateManager.swift",
                "LocalOCR/Sources/LocalOCRCore/Network/LANProxyServer.swift",
                "LocalOCR/Sources/LocalOCRCore/Settings/AppSettings.swift",
                isLite ? "LocalOCR/Sources/LocalOCRLite/LiteSettingsAndOnboardingView.swift" : "LocalOCR/Sources/LocalOCR/UI/Settings/SettingsView.swift"
            ]
        }
    }
}

public enum DiagnosticLogLevel: String, Codable, Sendable {
    case info
    case warning
    case error
}

public struct DiagnosticEvent: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let level: DiagnosticLogLevel
    public let domain: PicktypeFailureDomain
    public let source: String
    public let message: String
    public let detail: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: DiagnosticLogLevel,
        domain: PicktypeFailureDomain,
        source: String,
        message: String,
        detail: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.domain = domain
        self.source = source
        self.message = SensitiveDataRedactor.redact(message)
        self.detail = detail.map { SensitiveDataRedactor.redact($0) }
    }
}

public struct DiagnosticStorageStats: Sendable, Equatable {
    public var eventCount: Int
    public var appLogBytes: Int64
    public var serverLogBytes: Int64
    public var totalBytes: Int64

    public init(eventCount: Int = 0, appLogBytes: Int64 = 0, serverLogBytes: Int64 = 0, totalBytes: Int64 = 0) {
        self.eventCount = eventCount
        self.appLogBytes = appLogBytes
        self.serverLogBytes = serverLogBytes
        self.totalBytes = totalBytes
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

/// Thread-safe ring-buffer & JSONL diagnostic store shared across Full and Lite.
public final class DiagnosticSessionStore: @unchecked Sendable {
    public static let shared = DiagnosticSessionStore()

    public let rootURL: URL
    public let appLogURL: URL
    public let serverLogURL: URL
    public let archivesURL: URL

    private let maxRingBufferCount: Int
    private let lock = NSLock()
    private var ringBuffer: [DiagnosticEvent] = []
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public init(rootURL: URL? = nil, maxRingBufferCount: Int = 400) {
        let resolvedRoot = rootURL ?? {
            let fm = FileManager.default
            return fm.urls(for: .libraryDirectory, in: .userDomainMask).first?
                .appendingPathComponent("Logs/LocalOCR", isDirectory: true)
                ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/LocalOCR", isDirectory: true)
        }()
        self.rootURL = resolvedRoot
        self.appLogURL = resolvedRoot.appendingPathComponent("app.jsonl", isDirectory: false)
        self.serverLogURL = resolvedRoot.appendingPathComponent("server.log", isDirectory: false)
        self.archivesURL = resolvedRoot.appendingPathComponent("archives", isDirectory: true)
        self.maxRingBufferCount = max(20, maxRingBufferCount)
        loadExistingTail()
    }

    public func record(
        level: DiagnosticLogLevel,
        domain: PicktypeFailureDomain,
        source: String,
        message: String,
        detail: String? = nil,
        maxLogSizeMB: Int = 5
    ) {
        let event = DiagnosticEvent(level: level, domain: domain, source: source, message: message, detail: detail)
        lock.withLock {
            ringBuffer.append(event)
            if ringBuffer.count > maxRingBufferCount {
                ringBuffer.removeFirst(ringBuffer.count - maxRingBufferCount)
            }
            appendToDiskLocked(event, maxLogSizeMB: max(1, maxLogSizeMB))
        }
    }

    public func recentEvents(limit: Int = 100, domain: PicktypeFailureDomain? = nil) -> [DiagnosticEvent] {
        let snapshot = lock.withLock { ringBuffer }
        let filtered = domain.map { d in snapshot.filter { $0.domain == d } } ?? snapshot
        guard limit > 0, filtered.count > limit else { return filtered }
        return Array(filtered.suffix(limit))
    }

    public nonisolated static func extractLatestServerSession(from tail: String) -> String {
        guard let range = tail.range(of: "Started server process", options: .backwards) else {
            return tail
        }
        let lineStart = tail[..<range.lowerBound].lastIndex(of: "\n").map { tail.index(after: $0) } ?? tail.startIndex
        return String(tail[lineStart...])
    }

    public func recentErrorLines(limit: Int = 40) -> [String] {
        let events = recentEvents(limit: 200)
        var lines: [String] = []
        for ev in events where ev.level == .error || ev.level == .warning {
            let tag = ev.level.rawValue.uppercased()
            let extra = ev.detail.map { " — \($0)" } ?? ""
            lines.append("[\(tag)][\(ev.source)] \(ev.message)\(extra)")
        }
        let serverTail = Self.extractLatestServerSession(from: readFileTail(url: serverLogURL, maxBytes: 48_000))
        if !serverTail.isEmpty {
            let keys = [
                "error", "exception", "traceback", "fatal", "failed",
                " 401 ", " 403 ", " 500 ", " 502 ", " 503 ",
                "internal server error", "unauthorized", "forbidden"
            ]
            for raw in serverTail.components(separatedBy: .newlines) {
                let lower = raw.lowercased()
                if keys.contains(where: { lower.contains($0) }) {
                    lines.append("[SERVER] \(SensitiveDataRedactor.redact(raw))")
                }
            }
        }
        guard limit > 0, lines.count > limit else { return lines }
        return Array(lines.suffix(limit))
    }

    public func readCombinedLogText(maxBytes: Int = 120_000, includeServerLog: Bool = true) -> String {
        let iso = ISO8601DateFormatter()
        let events = recentEvents(limit: 200)
        var sections: [String] = []
        if !events.isEmpty {
            let formatted = events.map { ev -> String in
                let ts = iso.string(from: ev.timestamp)
                let extra = ev.detail.map { " | \($0)" } ?? ""
                return "[\(ts)] [\(ev.level.rawValue.uppercased())] [\(ev.domain.rawValue)] [\(ev.source)] \(ev.message)\(extra)"
            }.joined(separator: "\n")
            sections.append("=== App Events (\(events.count)) ===\n\(formatted)")
        }
        if includeServerLog {
            let server = readFileTail(url: serverLogURL, maxBytes: max(16_000, maxBytes / 2))
            if !server.isEmpty {
                sections.append("=== Backend server.log (tail) ===\n\(SensitiveDataRedactor.redact(server))")
            }
        }
        let combined = sections.joined(separator: "\n\n")
        if combined.utf8.count > maxBytes {
            return String(combined.suffix(maxBytes))
        }
        return combined
    }

    public func storageStats() -> DiagnosticStorageStats {
        let count = lock.withLock { ringBuffer.count }
        let appBytes = fileSize(appLogURL)
        let serverBytes = fileSize(serverLogURL)
        var archiveBytes: Int64 = 0
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: archivesURL, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) {
            for f in files {
                if let v = try? f.resourceValues(forKeys: [.fileSizeKey]), let s = v.fileSize {
                    archiveBytes += Int64(s)
                }
            }
        }
        return DiagnosticStorageStats(
            eventCount: count,
            appLogBytes: appBytes,
            serverLogBytes: serverBytes,
            totalBytes: appBytes + serverBytes + archiveBytes
        )
    }

    public func pruneLogs(maxAgeDays: Int, maxSizeMB: Int) {
        let maxBytes = max(1, maxSizeMB) * 1024 * 1024
        let fm = FileManager.default
        lock.withLock {
            trimIfOversizedLocked(url: appLogURL, maxBytes: maxBytes)
            trimIfOversizedLocked(url: serverLogURL, maxBytes: maxBytes)
            let cutoff = Date().addingTimeInterval(-Double(max(1, maxAgeDays)) * 86_400)
            if let files = try? fm.contentsOfDirectory(at: archivesURL, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
                for url in files {
                    let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantFuture
                    if mod < cutoff {
                        try? fm.removeItem(at: url)
                    }
                }
            }
        }
    }

    public func clearAllLogs() throws {
        let fm = FileManager.default
        try lock.withLock {
            ringBuffer.removeAll()
            if fm.fileExists(atPath: appLogURL.path) {
                try Data().write(to: appLogURL, options: .atomic)
            }
            if fm.fileExists(atPath: serverLogURL.path) {
                try Data().write(to: serverLogURL, options: .atomic)
            }
            if fm.fileExists(atPath: archivesURL.path) {
                try fm.removeItem(at: archivesURL)
            }
        }
    }

    public func exportDiagnosticBundle(
        to destinationZipURL: URL,
        settingsSnapshot: AppSettingsSnapshot,
        runtimeEnv: [String: String],
        edition: String,
        appVersion: String,
        installedModelsSummary: [[String: String]],
        runtimeDiagnostics: RuntimeDiagnosticsReport?,
        includeServerLog: Bool
    ) throws {
        let fm = FileManager.default
        let stageParent = fm.temporaryDirectory.appendingPathComponent("picktype-diag-\(UUID().uuidString)", isDirectory: true)
        let stageDir = stageParent.appendingPathComponent("Picktype-Diagnostics", isDirectory: true)
        defer { try? fm.removeItem(at: stageParent) }
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)

        let hardware = HardwareProfile.detect()
        let manifest: [String: Any] = [
            "schemaVersion": 1,
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "edition": edition,
            "appVersion": appVersion,
            "gitCommit": PicktypeBrand.gitCommit,
            "gitRepoURL": PicktypeBrand.gitRepoURL,
            "appBundlePath": Bundle.main.bundlePath,
            "logsRootPath": rootURL.path,
            "osVersion": ProcessInfo.processInfo.operatingSystemVersionString,
            "architecture": hardware.architecture,
            "chipFamily": hardware.chipFamily.rawValue,
            "memoryGB": hardware.memoryGB,
            "runtimeEnv": SensitiveDataRedactor.redactEnvironment(runtimeEnv),
            "recentErrors": recentErrorLines(limit: 80)
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try manifestData.write(to: stageDir.appendingPathComponent("manifest.json"), options: .atomic)

        var redactedSnapshot = settingsSnapshot
        redactedSnapshot.customPersonaPrompt = SensitiveDataRedactor.redact(redactedSnapshot.customPersonaPrompt)
        redactedSnapshot.subtitleCustomHotwords = SensitiveDataRedactor.redact(redactedSnapshot.subtitleCustomHotwords)
        let snapEncoder = JSONEncoder()
        snapEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let snapData = try snapEncoder.encode(redactedSnapshot)
        try snapData.write(to: stageDir.appendingPathComponent("settings.json"), options: .atomic)

        let modelsData = try JSONSerialization.data(withJSONObject: installedModelsSummary, options: [.prettyPrinted, .sortedKeys])
        try modelsData.write(to: stageDir.appendingPathComponent("models.json"), options: .atomic)

        if let runtimeDiagnostics {
            let rdData = try snapEncoder.encode(runtimeDiagnostics)
            try rdData.write(to: stageDir.appendingPathComponent("runtime_diagnostics.json"), options: .atomic)
        }

        let appLogText = readCombinedLogText(maxBytes: 256_000, includeServerLog: false)
        try Data(appLogText.utf8).write(to: stageDir.appendingPathComponent("app_events.log"), options: .atomic)

        if includeServerLog {
            let serverTail = SensitiveDataRedactor.redact(readFileTail(url: serverLogURL, maxBytes: 256_000))
            if !serverTail.isEmpty {
                try Data(serverTail.utf8).write(to: stageDir.appendingPathComponent("server.log"), options: .atomic)
            }
        }

        if fm.fileExists(atPath: destinationZipURL.path) {
            try fm.removeItem(at: destinationZipURL)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", stageDir.path, destinationZipURL.path]
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw NSError(domain: "PicktypeDiagnostics", code: Int(proc.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: errText.isEmpty ? "ditto failed" : errText
            ])
        }
    }

    // MARK: - Private Disk Helpers

    private func loadExistingTail() {
        let tail = readFileTail(url: appLogURL, maxBytes: 256_000)
        guard !tail.isEmpty else { return }
        var loaded: [DiagnosticEvent] = []
        for line in tail.components(separatedBy: .newlines) where !line.isEmpty {
            if let ev = try? decoder.decode(DiagnosticEvent.self, from: Data(line.utf8)) {
                loaded.append(ev)
            }
        }
        if loaded.count > maxRingBufferCount {
            loaded = Array(loaded.suffix(maxRingBufferCount))
        }
        lock.withLock { ringBuffer = loaded }
    }

    private func appendToDiskLocked(_ event: DiagnosticEvent, maxLogSizeMB: Int) {
        let fm = FileManager.default
        try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        trimIfOversizedLocked(url: appLogURL, maxBytes: maxLogSizeMB * 1024 * 1024)
        guard var data = try? encoder.encode(event) else { return }
        data.append(0x0A) // newline
        if fm.fileExists(atPath: appLogURL.path), let handle = try? FileHandle(forWritingTo: appLogURL) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        } else {
            try? data.write(to: appLogURL, options: .atomic)
        }
    }

    private func trimIfOversizedLocked(url: URL, maxBytes: Int) {
        let currentSize = fileSize(url)
        guard currentSize > Int64(maxBytes) else { return }
        let tail = readFileTail(url: url, maxBytes: max(64_000, maxBytes / 2))
        let banner = "... [older log entries trimmed automatically] ...\n"
        try? Data((banner + tail).utf8).write(to: url, options: .atomic)
    }

    private func readFileTail(url: URL, maxBytes: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        guard end > 0 else { return "" }
        let start = end > UInt64(maxBytes) ? end - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        let data = handle.readDataToEndOfFile()
        var text = String(decoding: data, as: UTF8.self)
        if start > 0, let firstNL = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: firstNL)...])
        }
        return text
    }

    private func fileSize(_ url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let num = attrs[.size] as? NSNumber else { return 0 }
        return num.int64Value
    }
}
