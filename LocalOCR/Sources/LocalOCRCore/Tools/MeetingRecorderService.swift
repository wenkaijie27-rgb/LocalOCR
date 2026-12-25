import AppKit
@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import Observation
@preconcurrency import ScreenCaptureKit

public enum MeetingRecordingMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case audioOnly
    case audioAndVideo

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .audioOnly: "m4a"
        case .audioAndVideo: "mp4"
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .audioOnly: L10n.t("仅录音频 (.m4a)", "Audio Only (.m4a)", lang)
        case .audioAndVideo: L10n.t("录屏+音频 (.mp4)", "Screen + Audio (.mp4)", lang)
        }
    }

    public func localizedShortLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .audioOnly: L10n.t("音频 .m4a", "Audio .m4a", lang)
        case .audioAndVideo: L10n.t("视频 .mp4", "Video .mp4", lang)
        }
    }
}

/// Where a recording is in the subtitle queue, for its row in the recordings list.
public struct MeetingTranscriptionProgress: Equatable, Sendable {
    public let text: String
    public let failed: Bool
    public let detail: String?
    public init(text: String, failed: Bool, detail: String? = nil) {
        self.text = text
        self.failed = failed
        self.detail = detail
    }
}

public enum MeetingRecorderState: Equatable, Sendable {
    case idle
    case preparing
    case recording(startedAt: Date)
    case finishing
    case error(String)

    public var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .preparing, .recording, .finishing: true
        case .idle, .error: false
        }
    }
}

public struct MeetingDisplayChoice: Identifiable, Equatable, Hashable, Sendable {
    public let id: CGDirectDisplayID
    public let name: String
    public let width: Int
    public let height: Int

    public var label: String {
        "\(name) (\(width)×\(height))"
    }
}

public struct MeetingRecordingItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let url: URL
    public let fileName: String
    public let fileExtension: String
    public let createdAt: Date
    public let fileSizeBytes: Int64
    public let durationSeconds: Double

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    public var formattedDuration: String {
        let total = max(0, Int(durationSeconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

/// Pure, lock-free stereo interleaved Float32 mixer used by audio-only `.m4a` capture and verified by tests.
public enum StereoPCMStreamMixer {
    public static func mix(system: [Float], microphone: [Float]) -> [Float] {
        let n = max(system.count, microphone.count)
        guard n > 0 else { return [] }
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let sysSample = i < system.count ? system[i] : 0
            let micSample = i < microphone.count ? microphone[i] : 0
            out[i] = max(-1.0, min(1.0, sysSample + micSample))
        }
        return out
    }

    public static func computeNormalizedLevel(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sumSq: Float = 0
        for s in samples {
            sumSq += s * s
        }
        let rms = sqrt(sumSq / Float(samples.count))
        // Convert linear RMS into smooth 0...1 perceptual dB bar (-54dB floor -> 0dB ceiling)
        guard rms > 0.0001 else { return 0 }
        let db = 20.0 * log10(Double(rms))
        return max(0.0, min(1.0, (db + 54.0) / 54.0))
    }
}

/// How a recording came to its end.
enum MeetingRecordingEnding: Equatable, Sendable {
    case stoppedByUser
    /// "Stop sharing" in the system's own menu.
    case stoppedFromSystemMenu
    case interrupted(String)
}

/// What to tell the user when a recording is over.
struct MeetingRecordingOutcome: Equatable, Sendable {
    let title: String
    let detail: String
    let failed: Bool
    /// The user did not end it here, or it was lost: show it outside the recorder page too.
    let needsAttention: Bool

    static func make(ending: MeetingRecordingEnding, savedFileName: String?, lang: AppLanguage) -> MeetingRecordingOutcome {
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }
        var reason = ""
        if case .interrupted(let text) = ending { reason = text }
        guard let savedFileName else {
            return .init(
                title: t("会议录制没有保存", "Meeting recording was not saved"),
                detail: reason.isEmpty
                    ? t("没有写出可以播放的文件。请检查磁盘空间和屏幕录制权限，再录一次。", "No playable file was written. Check disk space and the Screen Recording permission, then record again.")
                    : t("录制中断，没有写出可以播放的文件：\(reason)", "Recording was interrupted and no playable file was written: \(reason)"),
                failed: true,
                needsAttention: true
            )
        }
        switch ending {
        case .stoppedByUser:
            return .init(title: t("会议录制已保存", "Meeting recording saved"), detail: t("已保存：\(savedFileName)", "Saved: \(savedFileName)"), failed: false, needsAttention: false)
        case .stoppedFromSystemMenu:
            return .init(title: t("会议录制已停止", "Meeting recording stopped"), detail: t("已从系统菜单停止，已保存：\(savedFileName)", "Stopped from the system menu. Saved: \(savedFileName)"), failed: false, needsAttention: true)
        case .interrupted:
            return .init(title: t("会议录制中断了", "Meeting recording was interrupted"), detail: t("中断前的内容已保存：\(savedFileName)。原因：\(reason)", "Saved up to that point: \(savedFileName). Reason: \(reason)"), failed: false, needsAttention: true)
        }
    }
}

/// A permission a recording needs and does not have.
public enum MeetingPermission: Equatable, Sendable {
    case screenRecording, microphone

    @MainActor
    public func openSettings() {
        switch self {
        case .screenRecording: EnvironmentSetupManager.openScreenRecordingSettings()
        case .microphone: MicrophoneAccess.openSettings()
        }
    }

    public func settingsButtonTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .screenRecording: L10n.t("打开屏幕录制设置", "Open Screen Recording Settings", lang)
        case .microphone: L10n.t("打开麦克风设置", "Open Microphone Settings", lang)
        }
    }
}

/// What the recorder has to say outside its own page.
public struct MeetingNotice: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case started, saved, failed, attention }

    public let kind: Kind
    public let title: String
    public let detail: String
    public var permission: MeetingPermission?

    /// The HUD message, the same in both editions. `shortcut` is nil while the global shortcut does not work.
    @MainActor
    public func hud(shortcut: String?, lang: AppLanguage, openRecorder: @escaping @MainActor () -> Void) -> HUDNotice {
        var lines = [detail]
        if kind == .started {
            lines.append(shortcut.map { L10n.t("再按 \($0) 停止并保存", "Press \($0) again to stop and save", lang) }
                ?? L10n.t("停止：状态栏图标的右键菜单", "To stop: right-click the menu bar icon", lang))
        }
        var actions: [HUDAction] = []
        if let permission {
            actions.append(HUDAction(id: "openPermission", title: permission.settingsButtonTitle(lang), prominent: true) { permission.openSettings() })
        }
        if kind != .started {
            actions.append(HUDAction(id: "openMeeting", title: L10n.t("查看", "Show", lang), perform: openRecorder))
        }
        let tone: HUDNotice.Tone = switch kind {
        case .started, .saved: permission == nil ? .success : .warning
        case .failed: .error
        case .attention: .warning
        }
        return HUDNotice(title: title, detail: lines.filter { !$0.isEmpty }.joined(separator: L10n.t("。", ". ", lang)), tone: tone, actions: actions)
    }
}

enum MeetingRecordingFile {
    /// The file is there, opens as media, and has audio or video with a length.
    static func isPlayable(_ url: URL) async -> Bool {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { return false }
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), CMTimeGetSeconds(duration) > 0,
              let tracks = try? await asset.load(.tracks) else { return false }
        return !tracks.isEmpty
    }
}

// MARK: - Serial Audio Engine (runs exclusively on a dedicated serial DispatchQueue)

private final class MeetingAudioEngine: NSObject, SCStreamOutput, SCStreamDelegate, SCRecordingOutputDelegate, @unchecked Sendable {
    let sampleQueue = DispatchQueue(label: "localocr.meeting.recorder.samples", qos: .userInitiated)
    private let captureSystem: Bool
    private let captureMic: Bool
    private let writeM4A: Bool

    private var assetWriter: AVAssetWriter?
    private var audioInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var framesWritten: Int64 = 0
    private var finished = false

    private let canonicalFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 48_000,
        channels: 2,
        interleaved: true
    )!
    private var sysConverter: AVAudioConverter?
    private var sysConverterSourceFormat: AVAudioFormat?
    private var micConverter: AVAudioConverter?
    private var micConverterSourceFormat: AVAudioFormat?

    private var sysBuffer: [Float] = []
    private var micBuffer: [Float] = []
    private var lastMeterDispatch: CFAbsoluteTime = 0

    var onLevelsUpdate: ((_ sys: Double, _ mic: Double) -> Void)?
    /// The system or the writer ended the recording; nil means the user stopped it from the system's own menu.
    var onInterrupted: ((_ reason: String?) -> Void)?
    /// Guards the flags that ScreenCaptureKit sets from its own queues.
    private let flagLock = NSLock()
    private var interruptionReported = false
    private var movieFileClosed = false

    init(
        outputURL: URL?,
        writeM4A: Bool,
        captureSystem: Bool,
        captureMic: Bool
    ) throws {
        self.writeM4A = writeM4A
        self.captureSystem = captureSystem
        self.captureMic = captureMic
        super.init()

        if writeM4A, let outputURL {
            if FileManager.default.fileExists(atPath: outputURL.path) {
                try FileManager.default.removeItem(at: outputURL)
            }
            let writer = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
            let aacSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else {
                throw NSError(domain: "LocalOCR.Meeting", code: -10, userInfo: [
                    NSLocalizedDescriptionKey: "Cannot attach AAC audio input to AVAssetWriter",
                ])
            }
            writer.add(input)
            guard writer.startWriting() else {
                throw writer.error ?? NSError(domain: "LocalOCR.Meeting", code: -11, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to start audio asset writer",
                ])
            }
            self.assetWriter = writer
            self.audioInput = input
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !finished, sampleBuffer.isValid, CMSampleBufferDataIsReady(sampleBuffer) else { return }

        switch type {
        case .audio:
            guard captureSystem, let interleaved = decodeInterleavedStereoFloat48k(sampleBuffer, isMic: false) else { return }
            let lvl = StereoPCMStreamMixer.computeNormalizedLevel(interleaved)
            emitLevels(sys: lvl, mic: nil)
            if writeM4A {
                sysBuffer.append(contentsOf: interleaved)
                flushAvailableMixedChunks()
            }
        case .microphone:
            guard captureMic, let interleaved = decodeInterleavedStereoFloat48k(sampleBuffer, isMic: true) else { return }
            let lvl = StereoPCMStreamMixer.computeNormalizedLevel(interleaved)
            emitLevels(sys: nil, mic: lvl)
            if writeM4A {
                micBuffer.append(contentsOf: interleaved)
                flushAvailableMixedChunks()
            }
        case .screen:
            break
        @unknown default:
            break
        }
    }

    /// Reports the first interruption only: a failed writer and a stopped stream often arrive together.
    private func reportInterruption(_ reason: String?) {
        let first = flagLock.withLock {
            defer { interruptionReported = true }
            return !interruptionReported
        }
        if first { onInterrupted?(reason) }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let userStopped = (error as? SCStreamError)?.code == .userStopped
        reportInterruption(userStopped ? nil : error.localizedDescription)
    }

    /// The .mp4 is closed by ScreenCaptureKit after the capture stops; wait for it before checking the file.
    func waitUntilMovieFileClosed(timeout: Duration = .seconds(15)) async {
        let deadline = ContinuousClock.now + timeout
        while !flagLock.withLock({ movieFileClosed }), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func finish() async {
        await withCheckedContinuation { continuation in
            sampleQueue.async { [self] in
                self.finished = true
                guard self.writeM4A, let writer = self.assetWriter, let input = self.audioInput else {
                    continuation.resume()
                    return
                }

                self.drainAllPendingAudio()
                input.markAsFinished()
                if !self.sessionStarted || writer.status != .writing {
                    if writer.status == .writing { writer.cancelWriting() }
                    continuation.resume()
                    return
                }
                writer.finishWriting {
                    continuation.resume()
                }
            }
        }
    }

    // MARK: - SCRecordingOutputDelegate

    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {}

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        flagLock.withLock { movieFileClosed = true }
        reportInterruption(error.localizedDescription)
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        flagLock.withLock { movieFileClosed = true }
    }

    // MARK: - Internal Audio Mixing & SampleBuffer Construction

    private func emitLevels(sys: Double?, mic: Double?) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastMeterDispatch >= 0.08 else { return }
        lastMeterDispatch = now
        onLevelsUpdate?(sys ?? -1, mic ?? -1)
    }

    private func flushAvailableMixedChunks() {
        let chunkSamples = 2048 * 2 // 2048 stereo frames
        let maxLagSamples = 8192 * 2

        if captureSystem && captureMic {
            while sysBuffer.count >= chunkSamples && micBuffer.count >= chunkSamples {
                let s = Array(sysBuffer.prefix(chunkSamples))
                let m = Array(micBuffer.prefix(chunkSamples))
                sysBuffer.removeFirst(chunkSamples)
                micBuffer.removeFirst(chunkSamples)
                appendMixedFloatPCM(StereoPCMStreamMixer.mix(system: s, microphone: m))
            }
            if sysBuffer.count > maxLagSamples && micBuffer.count < chunkSamples {
                let s = Array(sysBuffer.prefix(chunkSamples))
                sysBuffer.removeFirst(chunkSamples)
                appendMixedFloatPCM(s)
            }
            if micBuffer.count > maxLagSamples && sysBuffer.count < chunkSamples {
                let m = Array(micBuffer.prefix(chunkSamples))
                micBuffer.removeFirst(chunkSamples)
                appendMixedFloatPCM(m)
            }
        } else if captureSystem {
            while sysBuffer.count >= chunkSamples {
                let s = Array(sysBuffer.prefix(chunkSamples))
                sysBuffer.removeFirst(chunkSamples)
                appendMixedFloatPCM(s)
            }
        } else if captureMic {
            while micBuffer.count >= chunkSamples {
                let m = Array(micBuffer.prefix(chunkSamples))
                micBuffer.removeFirst(chunkSamples)
                appendMixedFloatPCM(m)
            }
        }
    }

    private func drainAllPendingAudio() {
        if !sysBuffer.isEmpty || !micBuffer.isEmpty {
            let mixed = StereoPCMStreamMixer.mix(system: sysBuffer, microphone: micBuffer)
            sysBuffer.removeAll()
            micBuffer.removeAll()
            if !mixed.isEmpty {
                appendMixedFloatPCM(mixed)
            }
        }
    }

    private func appendMixedFloatPCM(_ interleavedStereo: [Float]) {
        guard let writer = assetWriter, let input = audioInput else { return }
        let frameCount = AVAudioFrameCount(interleavedStereo.count / 2)
        guard frameCount > 0 else { return }

        guard let pcmBuf = AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: frameCount) else { return }
        pcmBuf.frameLength = frameCount
        if let dst = pcmBuf.floatChannelData?[0] {
            interleavedStereo.withUnsafeBufferPointer { src in
                guard let base = src.baseAddress else { return }
                dst.update(from: base, count: Int(frameCount) * 2)
            }
        }

        let pts = CMTime(value: framesWritten, timescale: 48_000)
        guard let sampleBuf = makeCMSampleBuffer(from: pcmBuf, presentationTime: pts) else { return }

        if !sessionStarted {
            writer.startSession(atSourceTime: .zero)
            sessionStarted = true
        }
        if input.isReadyForMoreMediaData {
            if input.append(sampleBuf) {
                framesWritten += Int64(frameCount)
            }
        }
        // For example the disk is full: say so now instead of recording into nothing.
        if writer.status == .failed {
            reportInterruption(writer.error?.localizedDescription ?? "AVAssetWriter failed")
        }
    }

    private func makeCMSampleBuffer(from buffer: AVAudioPCMBuffer, presentationTime: CMTime) -> CMSampleBuffer? {
        let frames = CMItemCount(buffer.frameLength)
        guard frames > 0 else { return nil }
        let asbd = buffer.format.streamDescription
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48_000),
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )
        var formatDesc: CMAudioFormatDescription?
        let descStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        guard descStatus == noErr, let formatDesc else { return nil }

        var sampleBuffer: CMSampleBuffer?
        let createStatus = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: false,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDesc,
            sampleCount: frames,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard createStatus == noErr, let sampleBuffer else { return nil }

        let setStatus = CMSampleBufferSetDataBufferFromAudioBufferList(
            sampleBuffer,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            bufferList: buffer.audioBufferList
        )
        guard setStatus == noErr else { return nil }
        return sampleBuffer
    }

    private func decodeInterleavedStereoFloat48k(_ sampleBuffer: CMSampleBuffer, isMic: Bool) -> [Float]? {
        guard let desc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(desc) else {
            return nil
        }
        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0 else { return nil }

        guard let srcFormat = AVAudioFormat(streamDescription: asbdPtr),
              let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frameCount) else {
            return nil
        }
        srcBuffer.frameLength = frameCount
        let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: srcBuffer.mutableAudioBufferList
        )
        guard copyStatus == noErr else { return nil }

        if srcFormat.isEqual(canonicalFormat), let ptr = srcBuffer.floatChannelData?[0] {
            return Array(UnsafeBufferPointer(start: ptr, count: Int(frameCount) * 2))
        }

        let converter: AVAudioConverter?
        if isMic {
            if micConverter == nil || micConverterSourceFormat?.isEqual(srcFormat) == false {
                micConverter = AVAudioConverter(from: srcFormat, to: canonicalFormat)
                micConverterSourceFormat = srcFormat
            }
            converter = micConverter
        } else {
            if sysConverter == nil || sysConverterSourceFormat?.isEqual(srcFormat) == false {
                sysConverter = AVAudioConverter(from: srcFormat, to: canonicalFormat)
                sysConverterSourceFormat = srcFormat
            }
            converter = sysConverter
        }
        guard let converter else { return nil }

        let ratio = canonicalFormat.sampleRate / max(1, srcFormat.sampleRate)
        let dstCapacity = max(128, AVAudioFrameCount(ceil(Double(frameCount) * ratio)) + 32)
        guard let dstBuffer = AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: dstCapacity) else {
            return nil
        }

        var fedInput = false
        var convError: NSError?
        converter.convert(to: dstBuffer, error: &convError) { _, outStatus in
            if fedInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            fedInput = true
            outStatus.pointee = .haveData
            return srcBuffer
        }
        guard convError == nil, dstBuffer.frameLength > 0, let outPtr = dstBuffer.floatChannelData?[0] else {
            return nil
        }
        return Array(UnsafeBufferPointer(start: outPtr, count: Int(dstBuffer.frameLength) * 2))
    }
}

/// Stealth ScreenCaptureKit meeting recorder supporting system audio, microphone, and screen+audio modes
/// with zero injection into third-party conferencing processes (Zoom, Tencent Meeting, Feishu, Teams).
@MainActor
@Observable
public final class MeetingRecorderService {
    public private(set) var state: MeetingRecorderState = .idle {
        didSet {
            if case .error(let msg) = state {
                DiagnosticSessionStore.shared.record(level: .error, domain: .meetingAndTools, source: "MeetingRecorderService", message: msg)
            }
        }
    }
    public private(set) var elapsedSeconds: TimeInterval = 0
    public private(set) var systemAudioLevel: Double = 0
    public private(set) var micAudioLevel: Double = 0
    public private(set) var availableDisplays: [MeetingDisplayChoice] = []
    public var selectedDisplayID: CGDirectDisplayID = CGMainDisplayID()
    public private(set) var recordings: [MeetingRecordingItem] = []
    public private(set) var statusMessage: String?
    /// Why the last recording could not be saved; nil once it was, or a new one starts.
    public private(set) var saveFailure: String?
    /// Set when the last start failed, or recorded less, because of a permission.
    public private(set) var missingPermission: MeetingPermission?
    /// Delete confirmation + undo toast for the recordings list.
    public let deletions = DestructiveActionCenter()
    /// 「这次用的词」 editor shown in the workbench (used when the recording is transcribed).
    public let termsEditor = SessionTermsEditorState()
    /// Called with the saved file after each recording stops. The full app uses it to queue subtitles.
    @ObservationIgnored public var onRecordingSaved: ((URL) -> Void)?
    /// Something to tell the user outside the recorder page.
    @ObservationIgnored public var onNotice: ((MeetingNotice) -> Void)?

    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var recordingOutput: SCRecordingOutput?
    @ObservationIgnored private var audioEngine: MeetingAudioEngine?
    @ObservationIgnored private var currentOutputURL: URL?
    @ObservationIgnored private var timer: Timer?

    public init() {}

    public func refreshDisplays() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let choices: [MeetingDisplayChoice] = content.displays.enumerated().map { idx, d in
                let name = NSScreen.screens.first {
                    ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == d.displayID
                }?.localizedName ?? "Display \(idx + 1)"
                return MeetingDisplayChoice(id: d.displayID, name: name, width: d.width, height: d.height)
            }
            availableDisplays = choices
            if !choices.contains(where: { $0.id == selectedDisplayID }), let first = choices.first {
                selectedDisplayID = first.id
            }
        } catch {
            availableDisplays = []
        }
    }

    public func refreshRecordings(settings: AppSettings) {
        let dir = settings.meetingOutputDirectoryURL
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path),
              let entries = try? fm.contentsOfDirectory(
                  at: dir,
                  includingPropertiesForKeys: [.creationDateKey, .fileSizeKey],
                  options: [.skipsHiddenFiles]
              ) else {
            recordings = []
            return
        }

        let supported = entries.filter {
            let ext = $0.pathExtension.lowercased()
            return ext == "m4a" || ext == "mp4"
        }

        var loaded: [MeetingRecordingItem] = []
        for url in supported {
            let vals = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
            let created = vals?.creationDate ?? Date.distantPast
            let size = Int64(vals?.fileSize ?? 0)
            let asset = AVURLAsset(url: url)
            let duration = CMTimeGetSeconds(asset.duration)
            loaded.append(MeetingRecordingItem(
                id: url.path,
                url: url,
                fileName: url.lastPathComponent,
                fileExtension: url.pathExtension.lowercased(),
                createdAt: created,
                fileSizeBytes: size,
                durationSeconds: duration.isFinite ? duration : 0
            ))
        }
        recordings = loaded.sorted { $0.createdAt > $1.createdAt }
    }

    /// The menu item that starts or stops recording, the same words in every menu.
    public func menuTitle(_ lang: AppLanguage, withElapsed: Bool = false) -> String {
        guard state.isRecording else { return L10n.t("开始后台会议录制", "Start Stealth Meeting Recording", lang) }
        let elapsed = withElapsed ? " (\(formattedElapsed))" : ""
        return L10n.t("停止会议录制", "Stop Meeting Recording", lang) + elapsed
    }

    /// False while a recording is being started or written.
    public var canToggle: Bool { state.isRecording || !state.isBusy }

    /// `announce`: say what happened in the HUD too (shortcut, menus, popover); the recorder page shows it itself.
    /// While a recording is being started or written this does nothing.
    public func toggleRecording(settings: AppSettings, announce: Bool = true) {
        if state.isRecording {
            Task { await stopRecording(settings: settings, announce: announce) }
        } else if !state.isBusy {
            Task { await startRecording(settings: settings, announce: announce) }
        }
    }

    private func failStart(_ message: String, permission: MeetingPermission? = nil, announce: Bool, lang: AppLanguage) {
        missingPermission = permission
        state = .error(message)
        if announce {
            onNotice?(MeetingNotice(kind: .failed, title: L10n.t("会议录制没有开始", "Meeting recording did not start", lang), detail: message, permission: permission))
        }
    }

    /// Why a start failed: a missing permission is named, anything else is passed on.
    static func startFailure(screenRecordingGranted: Bool, reason: String, lang: AppLanguage) -> (message: String, permission: MeetingPermission?) {
        guard !screenRecordingGranted else { return (reason, nil) }
        return (L10n.t(
            "没有「屏幕录制」权限，录会议需要它，只录声音也一样。打开后再试一次",
            "Screen Recording permission is off. Meeting recording needs it, even for audio only. Turn it on, then try again",
            lang
        ), .screenRecording)
    }

    public func startRecording(settings: AppSettings, announce: Bool = false) async {
        guard !state.isBusy else { return }
        let lang = settings.appLanguage
        state = .preparing
        statusMessage = nil
        saveFailure = nil
        missingPermission = nil

        let wantSys = settings.meetingCaptureSystemAudio
        var wantMic = settings.meetingCaptureMicrophone
        if !wantSys && !wantMic {
            failStart(L10n.t("请至少开启“系统声音”或“麦克风”中的一项。", "Enable System Audio or Microphone before recording.", lang), announce: announce, lang: lang)
            return
        }

        if wantMic {
            let granted = await MicrophoneAccess.request()
            if !granted {
                wantMic = false
                if !wantSys {
                    failStart(L10n.t("未获得麦克风权限，请在系统设置中授权。", "Microphone permission denied in System Settings.", lang), permission: .microphone, announce: announce, lang: lang)
                    return
                }
                missingPermission = .microphone
                statusMessage = L10n.t("未授权麦克风，已仅录制系统会议音频", "Mic permission unavailable — recording system audio only", lang)
            }
        }

        do {
            let dir = settings.meetingOutputDirectoryURL
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let targetDisplay = content.displays.first(where: { $0.displayID == selectedDisplayID }) ?? content.displays.first else {
                let failure = Self.startFailure(
                    screenRecordingGranted: EnvironmentSetupManager.isScreenRecordingGranted(),
                    reason: L10n.t("没有找到可以录制的显示器。", "No display to record was found.", lang),
                    lang: lang
                )
                failStart(failure.message, permission: failure.permission, announce: announce, lang: lang)
                return
            }

            let excludedApps = content.applications.filter {
                $0.processID == ProcessInfo.processInfo.processIdentifier
            }
            let filter = SCContentFilter(display: targetDisplay, excludingApplications: excludedApps, exceptingWindows: [])

            let mode = settings.meetingRecordingMode
            let stamp = Self.filenameFormatter.string(from: Date())
            let outputURL = dir.appendingPathComponent("Meeting-\(stamp).\(mode.fileExtension)")

            let config = SCStreamConfiguration()
            config.excludesCurrentProcessAudio = true
            config.capturesAudio = wantSys
            config.captureMicrophone = wantMic
            config.sampleRate = 48_000
            config.channelCount = 2

            if mode == .audioAndVideo {
                let scale = 2
                config.width = min(1920, max(640, targetDisplay.width * scale / 2))
                config.height = min(1200, max(480, targetDisplay.height * scale / 2))
                config.minimumFrameInterval = CMTime(value: 1, timescale: 15)
                config.showsCursor = true
            } else {
                // Minimal lightweight dummy screen frame when saving pure `.m4a` audio.
                config.width = 16
                config.height = 16
                config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                config.showsCursor = false
            }

            let engine = try MeetingAudioEngine(
                outputURL: mode == .audioOnly ? outputURL : nil,
                writeM4A: mode == .audioOnly,
                captureSystem: wantSys,
                captureMic: wantMic
            )
            engine.onLevelsUpdate = { [weak self] sys, mic in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if sys >= 0 { self.systemAudioLevel = sys }
                    if mic >= 0 { self.micAudioLevel = mic }
                }
            }
            engine.onInterrupted = { [weak self, weak engine] reason in
                Task { @MainActor [weak self] in
                    guard let self, let engine, self.audioEngine === engine else { return }
                    // Stopped before the start finished: let the start settle first.
                    while self.state == .preparing { try? await Task.sleep(for: .milliseconds(50)) }
                    await self.finishRecording(settings: settings, ending: reason.map(MeetingRecordingEnding.interrupted) ?? .stoppedFromSystemMenu)
                }
            }
            self.audioEngine = engine

            let newStream = SCStream(filter: filter, configuration: config, delegate: engine)
            if wantSys {
                try newStream.addStreamOutput(engine, type: .audio, sampleHandlerQueue: engine.sampleQueue)
            }
            if wantMic {
                try newStream.addStreamOutput(engine, type: .microphone, sampleHandlerQueue: engine.sampleQueue)
            }

            if mode == .audioAndVideo {
                let recConfig = SCRecordingOutputConfiguration()
                recConfig.outputURL = outputURL
                recConfig.outputFileType = .mp4
                recConfig.videoCodecType = .h264
                if #available(macOS 27.0, *) {
                    recConfig.mixesAudioWithMicrophone = true
                }
                let recOut = SCRecordingOutput(configuration: recConfig, delegate: engine)
                try newStream.addRecordingOutput(recOut)
                self.recordingOutput = recOut
            } else {
                self.recordingOutput = nil
            }

            try await newStream.startCapture()

            self.stream = newStream
            self.currentOutputURL = outputURL
            let startedAt = Date()
            self.elapsedSeconds = 0
            self.state = .recording(startedAt: startedAt)
            SoundFeedbackService.shared.play(.captureShutter, enabled: settings.playSound)
            startElapsedTimer(startedAt: startedAt)
            if announce {
                let screen = NSScreen.screens.first {
                    ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == targetDisplay.displayID
                }?.localizedName ?? ""
                let what = mode == .audioOnly
                    ? L10n.t("只录声音", "Audio only", lang)
                    : L10n.t("录声音和屏幕「\(screen)」", "Audio and the screen “\(screen)”", lang)
                onNotice?(MeetingNotice(
                    kind: .started,
                    title: L10n.t("开始录制会议", "Meeting recording started", lang),
                    detail: statusMessage ?? what,
                    permission: missingPermission
                ))
            }
        } catch {
            await audioEngine?.finish()
            await cleanupCaptureObjects()
            let failure = Self.startFailure(
                screenRecordingGranted: EnvironmentSetupManager.isScreenRecordingGranted(),
                reason: error.localizedDescription,
                lang: lang
            )
            failStart(failure.message, permission: failure.permission, announce: announce, lang: lang)
        }
    }

    public func stopRecording(settings: AppSettings, announce: Bool = false) async {
        await finishRecording(settings: settings, ending: .stoppedByUser, announce: announce)
    }

    /// Before quitting: waits for a start or a stop that is under way, stops the recording, and returns
    /// why the file could not be saved (nil when it was, or there was nothing to save).
    public func stopForQuit(settings: AppSettings) async -> String? {
        while state == .preparing { try? await Task.sleep(for: .milliseconds(50)) }
        await finishRecording(settings: settings, ending: .stoppedByUser)
        while state == .finishing { try? await Task.sleep(for: .milliseconds(50)) }
        return saveFailure
    }

    func finishRecording(settings: AppSettings, ending: MeetingRecordingEnding, announce: Bool = false) async {
        guard case .recording = state else { return }
        let lang = settings.appLanguage
        state = .finishing
        timer?.invalidate()
        timer = nil

        if let stream, let recOut = recordingOutput {
            try? stream.removeRecordingOutput(recOut)
        }
        if let stream {
            try? await stream.stopCapture()
        }
        if let engine = audioEngine {
            await engine.finish()
            if recordingOutput != nil { await engine.waitUntilMovieFileClosed() }
        }
        let outputURL = currentOutputURL
        await cleanupCaptureObjects()
        systemAudioLevel = 0
        micAudioLevel = 0
        elapsedSeconds = 0

        // "Saved" is only said after the file was read back.
        var savedURL: URL?
        if let outputURL, await MeetingRecordingFile.isPlayable(outputURL) { savedURL = outputURL }
        let outcome = MeetingRecordingOutcome.make(ending: ending, savedFileName: savedURL?.lastPathComponent, lang: lang)
        refreshRecordings(settings: settings)
        saveFailure = outcome.failed ? outcome.detail : nil
        state = outcome.failed ? .error(outcome.detail) : .idle
        statusMessage = outcome.failed ? nil : outcome.detail
        SoundFeedbackService.shared.play(outcome.failed ? .error : .ocrComplete, enabled: settings.playSound)
        if announce || outcome.needsAttention {
            onNotice?(MeetingNotice(kind: outcome.failed ? .failed : outcome.needsAttention ? .attention : .saved, title: outcome.title, detail: outcome.detail))
        }
        if let savedURL { onRecordingSaved?(savedURL) }
    }

    /// Puts the service into the state it has while recording into `outputURL`, without capturing anything.
    func simulateRecordingForTesting(to outputURL: URL) {
        currentOutputURL = outputURL
        state = .recording(startedAt: Date())
    }

    public func openRecording(_ item: MeetingRecordingItem) {
        NSWorkspace.shared.open(item.url)
    }

    /// The subtitle file saved next to a recording, if there is one (.srt first).
    public func subtitleFile(for item: MeetingRecordingItem) -> URL? {
        let stem = item.url.deletingPathExtension()
        return ["srt", "vtt", "ass", "txt"].map { stem.appendingPathExtension($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func setStatusMessage(_ message: String?) {
        statusMessage = message
    }

    public func revealInFinder(_ item: MeetingRecordingItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    /// Moves the recording (and subtitles exported next to it with the same name) to the Trash.
    public func deleteRecording(_ item: MeetingRecordingItem, settings: AppSettings) -> UndoableDeletion? {
        let fm = FileManager.default
        let stem = item.url.deletingPathExtension()
        let siblings = ["srt", "vtt", "ass", "txt", "md"].map { stem.appendingPathExtension($0) }.filter { fm.fileExists(atPath: $0.path) }
        var moved: [(URL, URL)] = []
        for url in [item.url] + siblings {
            if let landed = try? UserLibrary.trash(url) { moved.append((url, landed)) }
        }
        refreshRecordings(settings: settings)
        guard !moved.isEmpty else { return nil }
        let extra = siblings.isEmpty ? "" : L10n.t("（连同 \(siblings.count) 个同名字幕文件）", " (with \(siblings.count) subtitle files)", settings.appLanguage)
        return UndoableDeletion(message: L10n.t("已把「\(item.fileName)」移到废纸篓\(extra)", "Moved \"\(item.fileName)\" to the Trash\(extra)", settings.appLanguage)) { [weak self] in
            var ok = true
            for (original, trashed) in moved {
                if (try? UserLibrary.restore(from: trashed, to: original)) == nil { ok = false }
            }
            self?.refreshRecordings(settings: settings)
            return ok
        }
    }

    private func cleanupCaptureObjects() async {
        stream = nil
        recordingOutput = nil
        audioEngine = nil
        currentOutputURL = nil
    }

    private func startElapsedTimer(startedAt: Date) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.state.isRecording else { return }
                self.elapsedSeconds = Date().timeIntervalSince(startedAt)
            }
        }
    }

    private static let filenameFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return df
    }()

    public var formattedElapsed: String {
        let total = max(0, Int(elapsedSeconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}
