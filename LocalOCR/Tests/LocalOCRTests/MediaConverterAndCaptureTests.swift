import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Phase 1 · FFmpeg Media Converter, Timeout Safety & Lite Domain Labels")
struct MediaConverterAndCaptureTests {
    @Test("MediaConverterService.parseProbeJSON parses video, HDR, fps fraction, and audio metadata")
    func parseProbeJSONWorks() throws {
        let json = """
        {
          "format": {
            "format_name": "mov,mp4,m4a,3gp,3g2,mj2",
            "duration": "125.5",
            "size": "52428800",
            "bit_rate": "3342000"
          },
          "streams": [
            {
              "codec_type": "video",
              "codec_name": "hevc",
              "width": 3840,
              "height": 2160,
              "avg_frame_rate": "30000/1001",
              "color_transfer": "smpte2084",
              "color_primaries": "bt2020"
            },
            {
              "codec_type": "audio",
              "codec_name": "aac",
              "sample_rate": "48000",
              "channels": 2
            }
          ]
        }
        """
        let probe = try #require(MediaConverterService.parseProbeJSON(Data(json.utf8), fileSizeBytes: 1))
        #expect(probe.durationSeconds == 125.5)
        #expect(probe.fileSizeBytes == 52_428_800)
        #expect(probe.videoCodec == "hevc")
        #expect(probe.width == 3840)
        #expect(probe.height == 2160)
        #expect(probe.isHDR == true)
        #expect(probe.fps != nil && abs((probe.fps ?? 0) - 29.97) < 0.05)
        #expect(probe.audioCodec == "aac")
        #expect(probe.audioSampleRate == 48_000)
        #expect(probe.audioChannels == 2)
    }

    @Test("MediaConverterService.buildFFmpegArguments covers HW MP4, CPU x265, remux, FLAC loudnorm, GIF, and trim")
    func buildArgsCoversPresets() {
        let input = URL(fileURLWithPath: "/tmp/in.mkv")
        let output = URL(fileURLWithPath: "/tmp/out.mp4")
        let encs: Set<String> = ["h264_videotoolbox", "hevc_videotoolbox", "aac_at", "libx265"]

        // HW MP4
        var hw = MediaConversionOptions()
        hw.container = .mp4
        hw.videoEncoder = .autoHardware
        hw.qualityMode = .vbr
        hw.videoBitrateMbps = 8
        let hwArgs = MediaConverterService.buildFFmpegArguments(inputURL: input, outputURL: output, options: hw, probe: nil, availableEncoders: encs)
        #expect(hwArgs.contains("h264_videotoolbox"))
        #expect(hwArgs.contains("aac_at"))
        #expect(hwArgs.contains("+faststart"))

        // CPU x265 + CRF + 1080p + 30fps + trim
        var cpu = MediaConversionOptions()
        cpu.videoEncoder = .cpuX265
        cpu.qualityMode = .crf
        cpu.crfValue = 24
        cpu.resolution = .p1080
        cpu.frameRate = .fps30
        cpu.trimStartSeconds = 10
        cpu.trimEndSeconds = 40
        let cpuArgs = MediaConverterService.buildFFmpegArguments(inputURL: input, outputURL: output, options: cpu, probe: nil, availableEncoders: encs)
        #expect(cpuArgs.contains("libx265"))
        #expect(cpuArgs.contains("-crf"))
        #expect(cpuArgs.contains("24"))
        #expect(cpuArgs.contains("scale=-2:1080,fps=30"))
        #expect(cpuArgs.contains("-ss"))
        #expect(cpuArgs.contains("-t"))

        // Stream copy remux
        var remux = MediaConversionOptions()
        remux.videoEncoder = .streamCopy
        remux.audioCodec = .copy
        let remuxArgs = MediaConverterService.buildFFmpegArguments(inputURL: input, outputURL: output, options: remux, probe: nil, availableEncoders: encs)
        #expect(remuxArgs.contains("copy"))

        // FLAC audio extract + loudnorm
        var flac = MediaConversionOptions()
        flac.container = .flac
        flac.videoEncoder = .none
        flac.audioCodec = .flac
        flac.loudnessNormalize = true
        let flacArgs = MediaConverterService.buildFFmpegArguments(inputURL: input, outputURL: URL(fileURLWithPath: "/tmp/out.flac"), options: flac, probe: nil, availableEncoders: encs)
        #expect(flacArgs.contains("-vn"))
        #expect(flacArgs.contains("flac"))
        #expect(flacArgs.contains("loudnorm=I=-16:TP=-1.5:LRA=11"))

        // Animated GIF palettegen
        var gif = MediaConversionOptions()
        gif.container = .gif
        gif.resolution = .p480
        gif.frameRate = .fps15
        let gifArgs = MediaConverterService.buildFFmpegArguments(inputURL: input, outputURL: URL(fileURLWithPath: "/tmp/out.gif"), options: gif, probe: nil, availableEncoders: encs)
        #expect(gifArgs.joined(separator: " ").contains("palettegen"))
        #expect(gifArgs.contains("-an"))
    }

    @Test("MediaConverterService.parseProgressChunk & estimateOutputBytes return sensible metrics")
    func progressAndEstimates() throws {
        let chunk = """
        out_time_us=30000000
        speed=2.5x
        progress=continue
        """
        let parsed = try #require(MediaConverterService.parseProgressChunk(chunk, totalDurationSeconds: 120))
        #expect(abs(parsed.progress - 0.25) < 0.001)
        #expect(parsed.speed == "2.5x")
        #expect(parsed.etaSeconds != nil && abs((parsed.etaSeconds ?? 0) - 36.0) < 0.1)

        let probe = MediaProbeInfo(
            durationSeconds: 60,
            fileSizeBytes: 50_000_000,
            containerName: "mp4",
            videoCodec: "h264",
            width: 1920,
            height: 1080,
            fps: 30,
            isHDR: false,
            audioCodec: "aac",
            audioSampleRate: 48_000,
            audioChannels: 2,
            bitRate: 6_000_000
        )
        var opt = MediaConversionOptions()
        opt.videoEncoder = .autoHardware
        opt.qualityMode = .vbr
        opt.videoBitrateMbps = 4.0
        opt.audioBitrateKbps = 128
        let est = try #require(MediaConverterService.estimateOutputBytes(probe: probe, options: opt))
        #expect(est > 20_000_000 && est < 40_000_000)
    }

    @Test("TranslationService.withHardTimeout cancels hung work and PicktypeFailureDomain localizes Lite labels")
    func timeoutAndLiteDomainLabels() async {
        do {
            _ = try await TranslationService.withHardTimeout(seconds: 0.12) {
                try await Task.sleep(for: .seconds(5))
                return "never"
            }
            Issue.record("Expected timeout error")
        } catch {
            #expect(error.localizedDescription.contains("超时") || error.localizedDescription.lowercased().contains("timed out"))
        }

        let ocrLite = PicktypeFailureDomain.ocrAndModels.shortTitle(.zhHans, isLite: true)
        let trLite = PicktypeFailureDomain.translationAndComic.shortTitle(.zhHans, isLite: true)
        #expect(!ocrLite.contains("模型"))
        #expect(!trLite.contains("漫画"))
        #expect(ocrLite.contains("Vision"))
    }
}
