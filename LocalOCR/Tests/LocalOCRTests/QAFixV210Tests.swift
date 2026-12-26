import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.1.0 QA Regression Fixes (P1-1..P1-3, P2-1..P2-4)")
struct QAFixV210Tests {
    @Test("P1-1: BatchOCRManager.matchingItemIndex resolves /tmp vs /private/tmp symlinks and unique filenames")
    func batchPathMatching() {
        let items = [
            BatchQueueItem(sourceURL: URL(fileURLWithPath: "/tmp/localocr_qa/test_ocr.png"), status: .queued),
            BatchQueueItem(sourceURL: URL(fileURLWithPath: "/tmp/localocr_qa/test_scan.pdf"), status: .queued),
        ]
        #expect(BatchOCRManager.matchingItemIndex(forSourcePath: "/private/tmp/localocr_qa/test_ocr.png", in: items) == 0)
        #expect(BatchOCRManager.matchingItemIndex(forSourcePath: "/private/tmp/localocr_qa/test_scan.pdf", in: items) == 1)
        #expect(BatchOCRManager.matchingItemIndex(forSourcePath: "/some/other/dir/test_scan.pdf", in: items) == 1)
        #expect(BatchOCRManager.matchingItemIndex(forSourcePath: "/nonexistent/unknown.pdf", in: items) == nil)
    }

    @Test("P2-1: SubtitleManager.friendlyFFmpegError strips pointer addresses and translates common failures")
    func friendlyFFmpegErrorMapping() {
        let raw = "[in#0 @ 0x7c4f014000] moov atom not found\nError opening input file fake_video.mp4."
        let zh = SubtitleManager.friendlyFFmpegError(raw, lang: .zhHans)
        let en = SubtitleManager.friendlyFFmpegError(raw, lang: .en)
        #expect(!zh.contains("0x"))
        #expect(zh.contains("无法读取音视频轨"))
        #expect(!en.contains("0x"))
        #expect(en.lowercased().contains("corrupted") || en.lowercased().contains("invalid"))

        let noAudio = "[out#0/wav @ 0x1234] Output file does not contain any stream"
        #expect(SubtitleManager.friendlyFFmpegError(noAudio, lang: .zhHans).contains("不包含音频轨"))
    }

    @Test("P1-3: OCRCoordinator.isSingleImageFile identifies single images vs PDFs/folders")
    func singleImageDetection() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_single_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let img = dir.appendingPathComponent("shot.png")
        let pdf = dir.appendingPathComponent("doc.pdf")
        try Data([0x89, 0x50]).write(to: img)
        try Data("%PDF".utf8).write(to: pdf)

        #expect(OCRCoordinator.isSingleImageFile(img) == true)
        #expect(OCRCoordinator.isSingleImageFile(pdf) == false)
        #expect(OCRCoordinator.isSingleImageFile(dir) == false)
    }

    @Test("P2-3: DocumentConverterService.fileSize recursively sums .rtfd package bundles and formats <1KB cleanly")
    func rtfdRecursiveFileSize() throws {
        let fm = FileManager.default
        let rtfd = fm.temporaryDirectory.appendingPathComponent("sample_\(UUID().uuidString).rtfd", isDirectory: true)
        try fm.createDirectory(at: rtfd, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: rtfd) }

        try Data(repeating: 0x41, count: 600).write(to: rtfd.appendingPathComponent("TXT.rtf"))
        try Data(repeating: 0x42, count: 2400).write(to: rtfd.appendingPathComponent("attachment.png"))

        let total = DocumentConverterService.fileSize(at: rtfd)
        #expect(total == 3000)

        let smallInfo = DocumentProbeInfo(fileSizeBytes: 512, sourceExtension: "md", estimatedWordCount: 10, isPackageBundle: false)
        #expect(smallInfo.formattedSize == "512 B")
    }
}
