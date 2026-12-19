import Foundation

public enum SubtitleExportFormat: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case srt
    case ass
    case vtt
    case txt

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .srt: "SRT 字幕 (.srt)"
        case .ass: "ASS 双语样式 (.ass)"
        case .vtt: "WebVTT (.vtt)"
        case .txt: "纯文本 (.txt)"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .srt: L10n.t("SRT 字幕 (.srt)", "SRT Subtitles (.srt)", lang)
        case .ass: L10n.t("ASS 双语样式 (.ass)", "ASS Styled Bilingual (.ass)", lang)
        case .vtt: "WebVTT (.vtt)"
        case .txt: L10n.t("纯文本 (.txt)", "Plain Text (.txt)", lang)
        }
    }

    public var cliFlag: String? {
        switch self {
        case .srt: "-osrt"
        case .ass: nil
        case .vtt: "-ovtt"
        case .txt: "-otxt"
        }
    }
}

public enum SubtitleLanguage: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case zh
    case auto
    case en
    case ja
    case ko

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .zh: "中文 (zh)"
        case .auto: "自动检测 (auto)"
        case .en: "English (en)"
        case .ja: "日本語 (ja)"
        case .ko: "한국어 (ko)"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .zh: L10n.t("中文 (zh)", "Chinese (zh)", lang)
        case .auto: L10n.t("自动检测 (auto)", "Auto Detect (auto)", lang)
        case .en: "English (en)"
        case .ja: "日本語 (ja)"
        case .ko: "한국어 (ko)"
        }
    }
}

public struct DiscoveredWhisperModel: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let path: String
    public let sizeMB: Int
    public let hasCoreML: Bool

    public init(id: String, displayName: String, path: String, sizeMB: Int, hasCoreML: Bool) {
        self.id = id
        self.displayName = displayName
        self.path = path
        self.sizeMB = sizeMB
        self.hasCoreML = hasCoreML
    }

    public var pickerLabel: String {
        let accel = hasCoreML ? " · CoreML" : ""
        if sizeMB > 0 {
            return "\(displayName) (\(sizeMB) MB\(accel))"
        }
        return "\(displayName)\(accel)"
    }
}

public enum SubtitleFileStatus: Equatable, Sendable {
    case queued
    case extractingAudio
    case transcribing(percent: Int)
    case done(elapsedSec: Double, outputs: [BatchOutputFile])
    case error(String)

    public var isFinished: Bool {
        switch self {
        case .done, .error: true
        case .queued, .extractingAudio, .transcribing: false
        }
    }
}

public struct SubtitleQueueItem: Identifiable, Equatable, Sendable {
    public var id: String { sourceURL.path }
    public let sourceURL: URL
    public var status: SubtitleFileStatus
    public let isAudioOnly: Bool
    public let isSubtitleFile: Bool
    /// Untranslated transcript (.srt) the proofreading editor opens; kept in Application Support
    /// when the user did not ask for an .srt export.
    public var editableSubtitlePath: String?

    public var fileName: String { sourceURL.lastPathComponent }

    public init(
        sourceURL: URL,
        status: SubtitleFileStatus = .queued,
        isAudioOnly: Bool = false,
        isSubtitleFile: Bool = false
    ) {
        self.sourceURL = sourceURL
        self.status = status
        self.isAudioOnly = isAudioOnly
        self.isSubtitleFile = isSubtitleFile
    }
}

public struct SubtitleRunningProgress: Equatable, Sendable {
    public let completedFiles: Int
    public let totalFiles: Int
    public let currentFile: String
    public let filePercent: Int
    public let overallPercent: Int
    public let stage: String
    public let elapsedSec: Double
    public let etaSec: Double?

    public init(
        completedFiles: Int,
        totalFiles: Int,
        currentFile: String,
        filePercent: Int,
        overallPercent: Int,
        stage: String,
        elapsedSec: Double,
        etaSec: Double?
    ) {
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
        self.currentFile = currentFile
        self.filePercent = filePercent
        self.overallPercent = overallPercent
        self.stage = stage
        self.elapsedSec = elapsedSec
        self.etaSec = etaSec
    }
}

public enum SubtitleJobState: Equatable, Sendable {
    case idle
    case running(SubtitleRunningProgress)
    case completed(completed: Int, total: Int, elapsedSec: Double, outputSummary: String)
    case cancelled
    case failed(String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

public enum WhisperProgressParser {
    private static let pattern = try! NSRegularExpression(pattern: #"progress\s*=\s*(\d+)%"#, options: [.caseInsensitive])

    nonisolated public static func parsePercent(from line: String) -> Int? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = pattern.firstMatch(in: line, range: range),
              match.numberOfRanges >= 2,
              let pctRange = Range(match.range(at: 1), in: line),
              let value = Int(line[pctRange]) else {
            return nil
        }
        return max(0, min(100, value))
    }
}
