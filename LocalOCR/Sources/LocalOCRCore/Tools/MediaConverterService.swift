import AppKit
import Foundation
import Observation

// MARK: - Output Container & Codec Models

public enum MediaOutputContainer: String, CaseIterable, Identifiable, Codable, Sendable {
    case mp4, mov, mkv, webm, gif, webp
    case m4a, mp3, flac, wav, opus, ogg

    public var id: String { rawValue }
    public var fileExtension: String { rawValue }

    public var isAudioOnly: Bool {
        switch self {
        case .m4a, .mp3, .flac, .wav, .opus, .ogg: true
        default: false
        }
    }

    public var isAnimatedImage: Bool {
        self == .gif || self == .webp
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .mp4: "MP4"
        case .mov: "MOV"
        case .mkv: "MKV"
        case .webm: "WebM"
        case .gif: L10n.t("GIF 动图", "Animated GIF", lang)
        case .webp: L10n.t("WebP 动图", "Animated WebP", lang)
        case .m4a: "M4A (AAC)"
        case .mp3: "MP3"
        case .flac: L10n.t("FLAC 无损", "FLAC Lossless", lang)
        case .wav: L10n.t("WAV 无损", "WAV Uncompressed", lang)
        case .opus: "Opus"
        case .ogg: "OGG Vorbis"
        }
    }
}

public enum MediaVideoEncoder: String, CaseIterable, Identifiable, Codable, Sendable {
    case autoHardware
    case hevcHardware
    case cpuX264
    case cpuX265
    case cpuAV1
    case streamCopy
    case none

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .autoHardware: L10n.t("H.264 硬件加速", "H.264 Hardware", lang)
        case .hevcHardware: L10n.t("H.265 硬件加速", "HEVC Hardware", lang)
        case .cpuX264: L10n.t("H.264 软件编码", "H.264 Software (x264)", lang)
        case .cpuX265: L10n.t("H.265 软件编码", "HEVC Software (x265)", lang)
        case .cpuAV1: L10n.t("AV1 软件编码", "AV1 Software (SVT-AV1)", lang)
        case .streamCopy: L10n.t("直接复制（不重编码）", "Stream Copy (Remux)", lang)
        case .none: L10n.t("无视频", "No Video", lang)
        }
    }
}

public enum MediaQualityMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case crf
    case vbr
    case cbr

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .crf: L10n.t("恒定画质", "Constant Quality (CRF)", lang)
        case .vbr: L10n.t("动态码率 (VBR)", "Variable Bitrate (VBR)", lang)
        case .cbr: L10n.t("固定码率 (CBR)", "Constant Bitrate (CBR)", lang)
        }
    }
}

public enum MediaResolutionPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case original, p2160, p1080, p720, p480, custom

    public var id: String { rawValue }

    public var maxHeight: Int? {
        switch self {
        case .original, .custom: nil
        case .p2160: 2160
        case .p1080: 1080
        case .p720: 720
        case .p480: 480
        }
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .original: L10n.t("保持原分辨率", "Original", lang)
        case .p2160: "4K (2160p)"
        case .p1080: "1080p"
        case .p720: "720p"
        case .p480: "480p"
        case .custom: L10n.t("自定义尺寸", "Custom", lang)
        }
    }
}

public enum MediaFrameRatePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case original, fps60, fps30, fps24, fps15

    public var id: String { rawValue }

    public var numericFPS: Int? {
        switch self {
        case .original: nil
        case .fps60: 60
        case .fps30: 30
        case .fps24: 24
        case .fps15: 15
        }
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .original: L10n.t("保持原帧率", "Original", lang)
        case .fps60: "60 fps"
        case .fps30: "30 fps"
        case .fps24: "24 fps"
        case .fps15: "15 fps"
        }
    }
}

public enum MediaAudioCodec: String, CaseIterable, Identifiable, Codable, Sendable {
    case aac, mp3, flac, opus, pcm, copy, none

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .aac: "AAC"
        case .mp3: "MP3"
        case .flac: L10n.t("FLAC 无损", "FLAC", lang)
        case .opus: "Opus"
        case .pcm: "PCM (WAV)"
        case .copy: L10n.t("直接复制音轨", "Copy Audio", lang)
        case .none: L10n.t("静音（去音轨）", "Mute / Strip Audio", lang)
        }
    }
}

public struct MediaConversionOptions: Codable, Equatable, Sendable {
    public var container: MediaOutputContainer = .mp4
    public var videoEncoder: MediaVideoEncoder = .autoHardware
    public var qualityMode: MediaQualityMode = .crf
    public var crfValue: Int = 23
    public var videoBitrateMbps: Double = 6.0
    public var resolution: MediaResolutionPreset = .original
    public var customWidth: Int = 1920
    public var customHeight: Int = 1080
    public var frameRate: MediaFrameRatePreset = .original
    public var hdrToSDR: Bool = false
    public var stripAudio: Bool = false
    public var trimStartSeconds: Double? = nil
    public var trimEndSeconds: Double? = nil
    public var audioCodec: MediaAudioCodec = .aac
    public var audioBitrateKbps: Int = 192
    public var audioSampleRate: Int = 0
    public var audioChannels: Int = 0
    public var loudnessNormalize: Bool = false
    public var outputDirectory: String = ""
    public var sendToSubtitlesAfterConvert: Bool = false

    public init() {}
}

public struct MediaConversionPreset: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let nameZh: String
    public let nameEn: String
    public let icon: String
    public let options: MediaConversionOptions
    public let isBuiltIn: Bool

    public func localizedName(_ lang: AppLanguage) -> String {
        L10n.t(nameZh, nameEn, lang)
    }

    public static let builtIn: [MediaConversionPreset] = {
        func make(
            _ id: String, zh: String, en: String, _ icon: String,
            configure: (inout MediaConversionOptions) -> Void
        ) -> MediaConversionPreset {
            var opt = MediaConversionOptions()
            configure(&opt)
            return MediaConversionPreset(id: id, nameZh: zh, nameEn: en, icon: icon, options: opt, isBuiltIn: true)
        }
        return [
            make("mp4-hw", zh: "通用 MP4（硬件）", en: "MP4 (HW Fast)", "bolt.fill") {
                $0.container = .mp4
                $0.videoEncoder = .autoHardware
                $0.qualityMode = .vbr
                $0.videoBitrateMbps = 6.0
                $0.audioCodec = .aac
                $0.audioBitrateKbps = 192
            },
            make("hevc-compact", zh: "省空间 H.265", en: "HEVC Compact", "archivebox.fill") {
                $0.container = .mp4
                $0.videoEncoder = .hevcHardware
                $0.qualityMode = .vbr
                $0.videoBitrateMbps = 4.0
                $0.audioCodec = .aac
                $0.audioBitrateKbps = 160
            },
            make("remux-copy", zh: "无损换壳", en: "Remux (Copy)", "arrow.left.arrow.right") {
                $0.container = .mp4
                $0.videoEncoder = .streamCopy
                $0.audioCodec = .copy
            },
            make("audio-flac", zh: "提取 FLAC 无损", en: "Extract FLAC", "waveform") {
                $0.container = .flac
                $0.videoEncoder = .none
                $0.audioCodec = .flac
            },
            make("audio-m4a", zh: "提取 M4A", en: "Extract M4A", "music.note") {
                $0.container = .m4a
                $0.videoEncoder = .none
                $0.audioCodec = .aac
                $0.audioBitrateKbps = 192
            },
            make("audio-mp3", zh: "提取 MP3 320k", en: "Extract MP3 320k", "hifispeaker") {
                $0.container = .mp3
                $0.videoEncoder = .none
                $0.audioCodec = .mp3
                $0.audioBitrateKbps = 320
            },
            make("audio-opus", zh: "提取 Opus 小体积", en: "Extract Opus", "waveform.path") {
                $0.container = .opus
                $0.videoEncoder = .none
                $0.audioCodec = .opus
                $0.audioBitrateKbps = 96
            },
            make("animated-gif", zh: "动图 GIF", en: "Animated GIF", "photo.on.rectangle.angled") {
                $0.container = .gif
                $0.videoEncoder = .none
                $0.stripAudio = true
                $0.resolution = .p480
                $0.frameRate = .fps15
            },
            make("animated-webp", zh: "动图 WebP", en: "Animated WebP", "sparkles.rectangle.stack") {
                $0.container = .webp
                $0.videoEncoder = .none
                $0.stripAudio = true
                $0.resolution = .p720
                $0.frameRate = .fps15
            },
        ]
    }()
}

// MARK: - Probe & Queue Models

public struct MediaProbeInfo: Equatable, Sendable {
    public var durationSeconds: Double
    public var fileSizeBytes: Int64
    public var containerName: String
    public var videoCodec: String?
    public var width: Int?
    public var height: Int?
    public var fps: Double?
    public var isHDR: Bool
    public var audioCodec: String?
    public var audioSampleRate: Int?
    public var audioChannels: Int?
    public var bitRate: Int64?

    public var hasVideo: Bool { videoCodec != nil && (width ?? 0) > 0 }

    public var formattedSummary: String {
        var parts: [String] = []
        if let vc = videoCodec {
            var vPart = vc.uppercased()
            if let w = width, let h = height { vPart += " \(w)×\(h)" }
            if let f = fps, f > 0 { vPart += String(format: " %.0ffps", f) }
            if isHDR { vPart += " HDR" }
            parts.append(vPart)
        }
        if let ac = audioCodec {
            var aPart = ac.uppercased()
            if let sr = audioSampleRate, sr > 0 { aPart += " \(sr / 1000)kHz" }
            parts.append(aPart)
        }
        if durationSeconds > 0 {
            parts.append(Self.formatDuration(durationSeconds))
        }
        return parts.joined(separator: " · ")
    }

    public static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 KB" }
        let fmt = ByteCountFormatter()
        fmt.allowedUnits = [.useKB, .useMB, .useGB]
        fmt.countStyle = .file
        return fmt.string(fromByteCount: bytes)
    }
}

public enum MediaConversionItemStatus: Equatable, Sendable {
    case queued
    case probing
    case converting(progress: Double, speed: String, etaSeconds: Double?)
    case completed(outputURL: URL, outputSizeBytes: Int64, elapsedMs: Int)
    case failed(String)
    case cancelled

    public var isBusy: Bool {
        switch self {
        case .probing, .converting: true
        default: false
        }
    }

    public var isCompleted: Bool {
        if case .completed = self { return true }
        return false
    }
}

public struct MediaConversionItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let inputURL: URL
    public var probe: MediaProbeInfo?
    public var status: MediaConversionItemStatus
    public var outputURL: URL?

    public init(
        id: UUID = UUID(),
        inputURL: URL,
        probe: MediaProbeInfo? = nil,
        status: MediaConversionItemStatus = .queued,
        outputURL: URL? = nil
    ) {
        self.id = id
        self.inputURL = inputURL
        self.probe = probe
        self.status = status
        self.outputURL = outputURL
    }
}

// MARK: - MediaConverterService

@MainActor
@Observable
public final class MediaConverterService {
    public nonisolated static let supportedInputExtensions: Set<String> = [
        "mp4", "mov", "mkv", "avi", "webm", "m4v", "flv", "ts", "m2ts", "wmv", "mpg", "mpeg",
        "mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "wma", "aiff", "caf"
    ]

    private static let customPresetsDefaultsKey = "localocr.mediaCustomPresets"

    public private(set) var items: [MediaConversionItem] = []
    public private(set) var isRunning = false
    public private(set) var ffmpegPath: String?
    public private(set) var ffprobePath: String?
    public private(set) var availableEncoders: Set<String> = []
    public private(set) var customPresets: [MediaConversionPreset] = []
    public var onCompletedItem: ((URL) -> Void)?
    public var telemetry: PipelineTelemetryStore?

    private var runTask: Task<Void, Never>?
    private var activeProcess: Process?
    private var cancelledItemIDs: Set<UUID> = []
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.customPresets = loadCustomPresets()
        refreshToolAvailability()
    }

    public var isFFmpegAvailable: Bool {
        ffmpegPath != nil
    }

    public func refreshToolAvailability() {
        let ff = LocalModelScanner.findExecutable("ffmpeg")
        let fp = LocalModelScanner.findExecutable("ffprobe")
        self.ffmpegPath = ff
        self.ffprobePath = fp
        if let ff {
            Task.detached(priority: .utility) {
                let encs = Self.detectAvailableEncoders(ffmpegPath: ff)
                await MainActor.run { [weak self] in
                    self?.availableEncoders = encs
                }
            }
        } else {
            self.availableEncoders = []
        }
    }

    // MARK: - Pure Helpers (Unit-Testable)

    public nonisolated static func collectSupportedInputs(from urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        var seen: Set<String> = []

        func appendIfValid(_ fileURL: URL) {
            let ext = fileURL.pathExtension.lowercased()
            guard supportedInputExtensions.contains(ext) else { return }
            let path = fileURL.standardizedFileURL.path
            guard seen.insert(path).inserted else { return }
            found.append(fileURL)
        }

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for case let child as URL in enumerator {
                        appendIfValid(child)
                    }
                }
            } else {
                appendIfValid(url)
            }
        }
        return found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public nonisolated static func parseFPS(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty, raw != "0/0" else {
            return nil
        }
        if raw.contains("/") {
            let parts = raw.split(separator: "/")
            guard parts.count == 2, let num = Double(parts[0]), let den = Double(parts[1]), den > 0 else {
                return nil
            }
            let val = num / den
            return val > 0 ? val : nil
        }
        if let val = Double(raw), val > 0 { return val }
        return nil
    }

    public nonisolated static func parseProbeJSON(_ data: Data, fileSizeBytes: Int64) -> MediaProbeInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let format = root["format"] as? [String: Any] ?? [:]
        let streams = root["streams"] as? [[String: Any]] ?? []

        let duration = (format["duration"] as? String).flatMap(Double.init)
            ?? (format["duration"] as? Double)
            ?? 0
        let containerName = (format["format_name"] as? String) ?? ""
        let bitRate = (format["bit_rate"] as? String).flatMap(Int64.init)
        let sizeFromFormat = (format["size"] as? String).flatMap(Int64.init) ?? fileSizeBytes

        var videoCodec: String?
        var width: Int?
        var height: Int?
        var fps: Double?
        var isHDR = false
        var audioCodec: String?
        var audioSampleRate: Int?
        var audioChannels: Int?

        for stream in streams {
            let type = (stream["codec_type"] as? String) ?? ""
            if type == "video", videoCodec == nil {
                videoCodec = stream["codec_name"] as? String
                width = stream["width"] as? Int
                height = stream["height"] as? Int
                fps = parseFPS(stream["avg_frame_rate"] as? String) ?? parseFPS(stream["r_frame_rate"] as? String)
                let transfer = ((stream["color_transfer"] as? String) ?? "").lowercased()
                let primaries = ((stream["color_primaries"] as? String) ?? "").lowercased()
                if transfer.contains("smpte2084") || transfer.contains("arib-std-b67") || primaries.contains("bt2020") {
                    isHDR = true
                }
            } else if type == "audio", audioCodec == nil {
                audioCodec = stream["codec_name"] as? String
                audioSampleRate = (stream["sample_rate"] as? String).flatMap(Int.init) ?? (stream["sample_rate"] as? Int)
                audioChannels = stream["channels"] as? Int
            }
        }

        return MediaProbeInfo(
            durationSeconds: max(0, duration),
            fileSizeBytes: max(0, sizeFromFormat),
            containerName: containerName,
            videoCodec: videoCodec,
            width: width,
            height: height,
            fps: fps,
            isHDR: isHDR,
            audioCodec: audioCodec,
            audioSampleRate: audioSampleRate,
            audioChannels: audioChannels,
            bitRate: bitRate
        )
    }

    public nonisolated static func parseProgressChunk(
        _ text: String,
        totalDurationSeconds: Double
    ) -> (progress: Double, speed: String, etaSeconds: Double?)? {
        let lines = text.components(separatedBy: .newlines)
        var outTimeUs: Double?
        var speedStr: String?
        var speedMultiplier: Double?
        var isEnd = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("out_time_us=") {
                let raw = String(trimmed.dropFirst("out_time_us=".count))
                if let val = Double(raw), val >= 0 { outTimeUs = val }
            } else if trimmed.hasPrefix("out_time_ms=") && outTimeUs == nil {
                let raw = String(trimmed.dropFirst("out_time_ms=".count))
                if let val = Double(raw), val >= 0 { outTimeUs = val }
            } else if trimmed.hasPrefix("speed=") {
                let raw = String(trimmed.dropFirst("speed=".count)).trimmingCharacters(in: .whitespaces)
                if !raw.isEmpty && raw != "N/A" {
                    speedStr = raw
                    let cleaned = raw.replacingOccurrences(of: "x", with: "")
                    speedMultiplier = Double(cleaned)
                }
            } else if trimmed == "progress=end" {
                isEnd = true
            }
        }

        if isEnd {
            return (1.0, speedStr ?? "—", 0)
        }
        guard let outTimeUs else { return nil }
        let outSec = outTimeUs / 1_000_000.0
        guard totalDurationSeconds > 0 else {
            return (0, speedStr ?? "—", nil)
        }
        let prog = min(0.999, max(0.0, outSec / totalDurationSeconds))
        let eta: Double? = {
            guard let m = speedMultiplier, m > 0.01 else { return nil }
            let remaining = max(0, totalDurationSeconds - outSec)
            return remaining / m
        }()
        return (prog, speedStr ?? "—", eta)
    }

    public nonisolated static func estimateOutputBytes(probe: MediaProbeInfo?, options: MediaConversionOptions) -> Int64? {
        guard let probe, probe.durationSeconds > 0 else { return nil }
        let start = max(0, options.trimStartSeconds ?? 0)
        let end = options.trimEndSeconds.map { min(probe.durationSeconds, $0) } ?? probe.durationSeconds
        let effectiveDuration = max(0.5, end - start)

        if options.videoEncoder == .streamCopy && options.audioCodec == .copy {
            let ratio = min(1.0, effectiveDuration / max(0.5, probe.durationSeconds))
            return Int64(Double(probe.fileSizeBytes) * ratio)
        }

        var bitsPerSecond: Double = 0
        if !options.container.isAudioOnly && !options.container.isAnimatedImage && options.videoEncoder != .none {
            switch options.qualityMode {
            case .vbr, .cbr:
                bitsPerSecond += max(0.2, options.videoBitrateMbps) * 1_000_000.0
            case .crf:
                let baseMbps: Double = switch options.resolution {
                case .p2160: 14.0
                case .p1080: 5.5
                case .p720: 3.0
                case .p480: 1.5
                case .original, .custom:
                    (probe.height ?? 1080) >= 1800 ? 12.0 : ((probe.height ?? 1080) >= 900 ? 5.0 : 2.5)
                }
                let qFactor = pow(0.89, Double(options.crfValue - 23))
                let codecFactor: Double = (options.videoEncoder == .hevcHardware || options.videoEncoder == .cpuX265) ? 0.68
                    : (options.videoEncoder == .cpuAV1 ? 0.55 : 1.0)
                bitsPerSecond += baseMbps * qFactor * codecFactor * 1_000_000.0
            }
        } else if options.container == .gif {
            bitsPerSecond += 2_200_000.0
        } else if options.container == .webp {
            bitsPerSecond += 900_000.0
        }

        if !options.stripAudio && !options.container.isAnimatedImage && options.audioCodec != .none {
            switch options.audioCodec {
            case .flac: bitsPerSecond += 900_000.0
            case .pcm: bitsPerSecond += 1_411_000.0
            case .copy: bitsPerSecond += 192_000.0
            case .aac, .mp3, .opus, .none:
                bitsPerSecond += Double(max(32, options.audioBitrateKbps)) * 1_000.0
            }
        }

        let estimated = Int64((bitsPerSecond / 8.0) * effectiveDuration)
        return max(1024, estimated)
    }

    public nonisolated static func buildFFmpegArguments(
        inputURL: URL,
        outputURL: URL,
        options: MediaConversionOptions,
        probe: MediaProbeInfo?,
        availableEncoders: Set<String>
    ) -> [String] {
        var args: [String] = ["-hide_banner", "-y", "-nostats", "-progress", "pipe:1"]

        // Trim before input for fast keyframe seek when start is provided
        if let start = options.trimStartSeconds, start > 0 {
            args.append(contentsOf: ["-ss", String(format: "%.3f", start)])
        }
        args.append(contentsOf: ["-i", inputURL.path])
        if let end = options.trimEndSeconds, end > 0 {
            let start = max(0, options.trimStartSeconds ?? 0)
            if end > start {
                args.append(contentsOf: ["-t", String(format: "%.3f", end - start)])
            }
        }

        // Animated GIF / WebP
        if options.container == .gif {
            var filters: [String] = []
            if let fps = options.frameRate.numericFPS {
                filters.append("fps=\(fps)")
            } else {
                filters.append("fps=15")
            }
            if let h = options.resolution.maxHeight {
                filters.append("scale=-2:\(h):flags=lanczos")
            } else if options.resolution == .custom {
                filters.append("scale=\(max(64, options.customWidth)):\(max(64, options.customHeight)):force_original_aspect_ratio=decrease")
            }
            let prefix = filters.joined(separator: ",")
            args.append(contentsOf: [
                "-vf", "\(prefix),split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=3",
                "-loop", "0",
                "-an",
                outputURL.path
            ])
            return args
        }

        if options.container == .webp {
            var filters: [String] = []
            if let fps = options.frameRate.numericFPS { filters.append("fps=\(fps)") }
            if let h = options.resolution.maxHeight {
                filters.append("scale=-2:\(h):flags=lanczos")
            } else if options.resolution == .custom {
                filters.append("scale=\(max(64, options.customWidth)):\(max(64, options.customHeight)):force_original_aspect_ratio=decrease")
            }
            if !filters.isEmpty { args.append(contentsOf: ["-vf", filters.joined(separator: ",")]) }
            args.append(contentsOf: ["-c:v", "libwebp", "-lossless", "0", "-q:v", "75", "-loop", "0", "-an", outputURL.path])
            return args
        }

        // Video handling
        if options.container.isAudioOnly || options.videoEncoder == .none {
            args.append("-vn")
        } else if options.videoEncoder == .streamCopy {
            args.append(contentsOf: ["-c:v", "copy"])
        } else {
            var vFilters: [String] = []
            if let h = options.resolution.maxHeight {
                vFilters.append("scale=-2:\(h)")
            } else if options.resolution == .custom {
                let cw = max(64, (options.customWidth / 2) * 2)
                let ch = max(64, (options.customHeight / 2) * 2)
                vFilters.append("scale=\(cw):\(ch):force_original_aspect_ratio=decrease,pad=ceil(iw/2)*2:ceil(ih/2)*2")
            }
            if let fps = options.frameRate.numericFPS {
                vFilters.append("fps=\(fps)")
            }
            if options.hdrToSDR && (probe?.isHDR ?? true) {
                vFilters.append("zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p")
            }
            if !vFilters.isEmpty {
                args.append(contentsOf: ["-vf", vFilters.joined(separator: ",")])
            }

            let resolvedCodec: String = {
                switch options.videoEncoder {
                case .autoHardware:
                    if options.container == .webm {
                        return availableEncoders.contains("libvpx-vp9") ? "libvpx-vp9" : "libx264"
                    }
                    return availableEncoders.contains("h264_videotoolbox") ? "h264_videotoolbox" : "libx264"
                case .hevcHardware:
                    return availableEncoders.contains("hevc_videotoolbox") ? "hevc_videotoolbox" : "libx265"
                case .cpuX264:
                    return "libx264"
                case .cpuX265:
                    return "libx265"
                case .cpuAV1:
                    return availableEncoders.contains("libsvtav1") ? "libsvtav1" : "libx265"
                case .streamCopy, .none:
                    return "copy"
                }
            }()

            args.append(contentsOf: ["-c:v", resolvedCodec])
            let isHW = resolvedCodec.hasSuffix("_videotoolbox")
            let clampedMbps = max(0.5, min(80.0, options.videoBitrateMbps))
            let kbps = Int((clampedMbps * 1000).rounded())

            if isHW {
                switch options.qualityMode {
                case .crf:
                    // VideoToolbox q:v ranges 1..100 (higher = better)
                    let q = max(35, min(92, 100 - (options.crfValue - 14) * 3))
                    args.append(contentsOf: ["-q:v", "\(q)"])
                case .vbr:
                    args.append(contentsOf: ["-b:v", "\(kbps)k", "-maxrate", "\(Int(Double(kbps) * 1.4))k", "-bufsize", "\(kbps * 2)k"])
                case .cbr:
                    args.append(contentsOf: ["-b:v", "\(kbps)k", "-minrate", "\(kbps)k", "-maxrate", "\(kbps)k", "-bufsize", "\(kbps)k"])
                }
                if resolvedCodec == "hevc_videotoolbox" && (options.container == .mp4 || options.container == .mov) {
                    args.append(contentsOf: ["-tag:v", "hvc1"])
                }
            } else {
                switch options.qualityMode {
                case .crf:
                    args.append(contentsOf: ["-crf", "\(max(14, min(38, options.crfValue)))"])
                    if resolvedCodec == "libvpx-vp9" { args.append(contentsOf: ["-b:v", "0"]) }
                case .vbr:
                    args.append(contentsOf: ["-b:v", "\(kbps)k"])
                case .cbr:
                    args.append(contentsOf: ["-b:v", "\(kbps)k", "-minrate", "\(kbps)k", "-maxrate", "\(kbps)k", "-bufsize", "\(kbps)k"])
                }
                if resolvedCodec == "libx264" || resolvedCodec == "libx265" {
                    args.append(contentsOf: ["-preset", "medium"])
                } else if resolvedCodec == "libsvtav1" {
                    args.append(contentsOf: ["-preset", "6"])
                }
            }
            if !options.hdrToSDR && (resolvedCodec == "libx264" || resolvedCodec == "libx265") {
                args.append(contentsOf: ["-pix_fmt", "yuv420p"])
            }
        }

        // Audio handling
        if options.stripAudio || options.audioCodec == .none {
            args.append("-an")
        } else if options.audioCodec == .copy {
            args.append(contentsOf: ["-c:a", "copy"])
        } else {
            let acName: String = switch options.audioCodec {
            case .aac: availableEncoders.contains("aac_at") ? "aac_at" : "aac"
            case .mp3: "libmp3lame"
            case .flac: "flac"
            case .opus: "libopus"
            case .pcm: "pcm_s16le"
            case .copy, .none: "copy"
            }
            args.append(contentsOf: ["-c:a", acName])
            if options.audioCodec == .aac || options.audioCodec == .mp3 || options.audioCodec == .opus {
                args.append(contentsOf: ["-b:a", "\(max(32, min(512, options.audioBitrateKbps)))k"])
            }
            if options.audioSampleRate > 0 {
                args.append(contentsOf: ["-ar", "\(options.audioSampleRate)"])
            }
            if options.audioChannels > 0 {
                args.append(contentsOf: ["-ac", "\(options.audioChannels)"])
            }
            if options.loudnessNormalize {
                args.append(contentsOf: ["-af", "loudnorm=I=-16:TP=-1.5:LRA=11"])
            }
        }

        if options.container == .mp4 || options.container == .mov {
            args.append(contentsOf: ["-movflags", "+faststart"])
        }

        args.append(outputURL.path)
        return args
    }

    public nonisolated static func resolveOutputURL(for inputURL: URL, options: MediaConversionOptions) -> URL {
        let fm = FileManager.default
        let dir: URL = {
            let raw = options.outputDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty {
                let expanded = (raw as NSString).expandingTildeInPath
                let custom = URL(fileURLWithPath: expanded, isDirectory: true)
                try? fm.createDirectory(at: custom, withIntermediateDirectories: true)
                return custom
            }
            return inputURL.deletingLastPathComponent()
        }()
        let stem = inputURL.deletingPathExtension().lastPathComponent
        let ext = options.container.fileExtension
        var candidate = dir.appendingPathComponent("\(stem).\(ext)")
        if candidate.standardizedFileURL.path == inputURL.standardizedFileURL.path || fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(stem)_converted.\(ext)")
            var idx = 2
            while fm.fileExists(atPath: candidate.path) {
                candidate = dir.appendingPathComponent("\(stem)_converted_\(idx).\(ext)")
                idx += 1
            }
        }
        return candidate
    }

    // MARK: - Queue Management

    public func addInputs(_ urls: [URL]) {
        let valid = Self.collectSupportedInputs(from: urls)
        appendCollectedInputs(valid)
    }

    public func addInputsAsync(_ urls: [URL], onComplete: (@MainActor () -> Void)? = nil) {
        guard !urls.isEmpty else {
            onComplete?()
            return
        }
        let hasDirectory = urls.contains { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        if !hasDirectory {
            addInputs(urls)
            onComplete?()
            return
        }
        Task.detached(priority: .userInitiated) {
            let valid = Self.collectSupportedInputs(from: urls)
            await MainActor.run { [weak self] in
                self?.appendCollectedInputs(valid)
                onComplete?()
            }
        }
    }

    private func appendCollectedInputs(_ valid: [URL]) {
        guard !valid.isEmpty else { return }
        let existingPaths = Set(items.map { $0.inputURL.standardizedFileURL.path })
        var addedIDs: [(UUID, URL)] = []
        for url in valid {
            let path = url.standardizedFileURL.path
            guard !existingPaths.contains(path) else { continue }
            let item = MediaConversionItem(inputURL: url, status: ffprobePath != nil ? .probing : .queued)
            items.append(item)
            addedIDs.append((item.id, url))
        }
        if let fp = ffprobePath {
            for (id, url) in addedIDs {
                Task.detached(priority: .utility) {
                    let probe = Self.runProbe(ffprobePath: fp, fileURL: url)
                    await MainActor.run { [weak self] in
                        guard let self, let idx = self.items.firstIndex(where: { $0.id == id }) else { return }
                        self.items[idx].probe = probe
                        if case .probing = self.items[idx].status {
                            self.items[idx].status = .queued
                        }
                    }
                }
            }
        }
    }

    public func removeItem(id: UUID) {
        if let idx = items.firstIndex(where: { $0.id == id }), items[idx].status.isBusy {
            cancelItem(id: id)
        }
        items.removeAll { $0.id == id }
    }

    public func clearCompleted() {
        items.removeAll {
            switch $0.status {
            case .completed, .cancelled, .failed: true
            default: false
            }
        }
    }

    public func clearAll() {
        cancelAll()
        items.removeAll()
    }

    public func cancelItem(id: UUID) {
        cancelledItemIDs.insert(id)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            if items[idx].status.isBusy {
                activeProcess?.terminate()
            }
            if !items[idx].status.isCompleted {
                items[idx].status = .cancelled
            }
        }
    }

    public func cancelAll() {
        for item in items where !item.status.isCompleted {
            cancelledItemIDs.insert(item.id)
        }
        runTask?.cancel()
        activeProcess?.terminate()
        activeProcess = nil
        isRunning = false
        for idx in items.indices {
            if case .converting = items[idx].status { items[idx].status = .cancelled }
            else if case .probing = items[idx].status { items[idx].status = .queued }
        }
    }

    public func shutdownSynchronously() {
        activeProcess?.terminate()
        activeProcess = nil
    }

    public func startConversion(options: MediaConversionOptions, playSound: Bool) {
        guard !isRunning else { return }
        if ffmpegPath == nil { refreshToolAvailability() }
        guard let ffmpeg = ffmpegPath else {
            DiagnosticSessionStore.shared.record(
                level: .error,
                domain: .meetingAndTools,
                source: "MediaConverterService",
                message: "FFmpeg not found; cannot start media conversion"
            )
            return
        }
        let targetIDs = items.compactMap { item -> UUID? in
            switch item.status {
            case .queued, .failed, .cancelled: return item.id
            default: return nil
            }
        }
        guard !targetIDs.isEmpty else { return }

        cancelledItemIDs.removeAll()
        isRunning = true
        let encoders = availableEncoders
        let blueprint = PipelineBlueprintFactory.mediaConvert(
            options: options,
            ffmpegReady: true,
            hwAccelReady: encoders.contains("h264_videotoolbox"),
            lang: L10n.currentLanguage
        )
        telemetry?.beginRun(.mediaConvert, blueprint: blueprint, inputCount: targetIDs.count)

        runTask = Task { [weak self] in
            guard let self else { return }
            var completedCount = 0
            for itemID in targetIDs {
                if Task.isCancelled { break }
                if self.cancelledItemIDs.contains(itemID) { continue }
                guard let idx = self.items.firstIndex(where: { $0.id == itemID }) else { continue }
                let inputURL = self.items[idx].inputURL
                let probe = self.items[idx].probe
                let outputURL = Self.resolveOutputURL(for: inputURL, options: options)
                let startTime = CFAbsoluteTimeGetCurrent()

                self.items[idx].outputURL = outputURL
                self.items[idx].status = .converting(progress: 0, speed: "—", etaSeconds: nil)
                self.telemetry?.enterStage(.mediaConvert, stage: .mediaProbe, blueprint: blueprint, progress: 0.1, detail: inputURL.lastPathComponent)
                if options.trimStartSeconds != nil || options.trimEndSeconds != nil {
                    self.telemetry?.enterStage(.mediaConvert, stage: .mediaTrim, blueprint: blueprint, progress: 0.2, detail: inputURL.lastPathComponent)
                }
                self.telemetry?.enterStage(.mediaConvert, stage: .mediaTranscode, blueprint: blueprint, progress: 0.05, detail: inputURL.lastPathComponent)

                let args = Self.buildFFmpegArguments(
                    inputURL: inputURL,
                    outputURL: outputURL,
                    options: options,
                    probe: probe,
                    availableEncoders: encoders
                )
                let totalDuration = max(0, (options.trimEndSeconds ?? probe?.durationSeconds ?? 0) - max(0, options.trimStartSeconds ?? 0))

                let result = await self.runSingleFFmpeg(
                    itemID: itemID,
                    ffmpegPath: ffmpeg,
                    args: args,
                    totalDurationSeconds: totalDuration > 0 ? totalDuration : (probe?.durationSeconds ?? 0)
                )

                guard let postIdx = self.items.firstIndex(where: { $0.id == itemID }) else { continue }
                let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - startTime) * 1000).rounded())

                if self.cancelledItemIDs.contains(itemID) || Task.isCancelled {
                    try? FileManager.default.removeItem(at: outputURL)
                    self.items[postIdx].status = .cancelled
                } else if result.exitCode == 0 {
                    self.telemetry?.enterStage(.mediaConvert, stage: .mediaMux, blueprint: blueprint, progress: 0.95, detail: outputURL.lastPathComponent)
                    let outSize = (try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? NSNumber)?.int64Value ?? 0
                    self.items[postIdx].status = .completed(outputURL: outputURL, outputSizeBytes: outSize, elapsedMs: elapsedMs)
                    completedCount += 1
                    DiagnosticSessionStore.shared.record(
                        level: .info,
                        domain: .meetingAndTools,
                        source: "MediaConverterService",
                        message: "Converted \(inputURL.lastPathComponent) → \(outputURL.lastPathComponent) in \(elapsedMs) ms"
                    )
                    if options.sendToSubtitlesAfterConvert {
                        self.onCompletedItem?(outputURL)
                    }
                } else {
                    let errMsg = result.stderrTail.isEmpty ? "FFmpeg exit \(result.exitCode)" : result.stderrTail
                    self.items[postIdx].status = .failed(errMsg)
                    DiagnosticSessionStore.shared.record(
                        level: .error,
                        domain: .meetingAndTools,
                        source: "MediaConverterService",
                        message: "Conversion failed for \(inputURL.lastPathComponent)",
                        detail: errMsg
                    )
                }
            }
            self.isRunning = false
            self.activeProcess = nil
            if completedCount > 0 {
                self.telemetry?.finishRun(.mediaConvert, blueprint: blueprint, outputCount: completedCount)
                SoundFeedbackService.shared.play(.ocrComplete, enabled: playSound)
            } else if !self.cancelledItemIDs.isEmpty {
                self.telemetry?.reset(.mediaConvert)
            } else {
                self.telemetry?.failStage(.mediaConvert, stage: .mediaTranscode, message: L10n.now("转码失败", "Conversion failed"))
            }
        }
    }

    // MARK: - Custom Presets

    public func saveCustomPreset(name: String, options: MediaConversionOptions) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = MediaConversionPreset(
            id: "custom-\(UUID().uuidString.prefix(8))",
            nameZh: trimmed,
            nameEn: trimmed,
            icon: "star.fill",
            options: options,
            isBuiltIn: false
        )
        customPresets.append(preset)
        persistCustomPresets()
    }

    public func deleteCustomPreset(id: String) {
        customPresets.removeAll { $0.id == id }
        persistCustomPresets()
    }

    private func loadCustomPresets() -> [MediaConversionPreset] {
        guard let data = defaults.data(forKey: Self.customPresetsDefaultsKey),
              let decoded = try? JSONDecoder().decode([MediaConversionPreset].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persistCustomPresets() {
        if let data = try? JSONEncoder().encode(customPresets) {
            defaults.set(data, forKey: Self.customPresetsDefaultsKey)
        }
    }

    // MARK: - Subprocess Execution

    private func runSingleFFmpeg(
        itemID: UUID,
        ffmpegPath: String,
        args: [String],
        totalDurationSeconds: Double
    ) async -> (exitCode: Int32, stderrTail: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        self.activeProcess = proc

        return await withCheckedContinuation { cont in
            final class StderrAccumulator: @unchecked Sendable {
                private let lock = NSLock()
                private var data = Data()
                func append(_ chunk: Data) {
                    lock.withLock {
                        data.append(chunk)
                        if data.count > 16_384 {
                            data.removeFirst(data.count - 8_192)
                        }
                    }
                }
                func tailString() -> String {
                    lock.withLock {
                        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                        return lines.suffix(3).joined(separator: " | ")
                    }
                }
            }

            let errAcc = StderrAccumulator()
            outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                guard !chunk.isEmpty else { return }
                let text = String(decoding: chunk, as: UTF8.self)
                if let parsed = Self.parseProgressChunk(text, totalDurationSeconds: totalDurationSeconds) {
                    Task { @MainActor in
                        guard let self,
                              let idx = self.items.firstIndex(where: { $0.id == itemID }),
                              case .converting = self.items[idx].status else { return }
                        self.items[idx].status = .converting(
                            progress: parsed.progress,
                            speed: parsed.speed,
                            etaSeconds: parsed.etaSeconds
                        )
                        self.telemetry?.updateStageProgress(.mediaConvert, stage: .mediaTranscode, progress: parsed.progress, detail: parsed.speed)
                    }
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if !chunk.isEmpty { errAcc.append(chunk) }
            }

            proc.terminationHandler = { process in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                let remainingErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                if !remainingErr.isEmpty { errAcc.append(remainingErr) }
                cont.resume(returning: (process.terminationStatus, errAcc.tailString()))
            }

            do {
                try proc.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                cont.resume(returning: (-1, error.localizedDescription))
            }
        }
    }

    private nonisolated static func detectAvailableEncoders(ffmpegPath: String) -> Set<String> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.arguments = ["-hide_banner", "-encoders"]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            var found: Set<String> = []
            for name in ["h264_videotoolbox", "hevc_videotoolbox", "prores_videotoolbox", "libx264", "libx265", "libsvtav1", "libvpx-vp9", "libwebp", "aac_at", "aac", "libmp3lame", "flac", "libopus"] {
                if text.contains(" \(name) ") {
                    found.insert(name)
                }
            }
            return found
        } catch {
            return []
        }
    }

    private nonisolated static func runProbe(ffprobePath: String, fileURL: URL) -> MediaProbeInfo? {
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffprobePath)
        proc.arguments = ["-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", fileURL.path]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return parseProbeJSON(data, fileSizeBytes: size)
        } catch {
            return nil
        }
    }
}
