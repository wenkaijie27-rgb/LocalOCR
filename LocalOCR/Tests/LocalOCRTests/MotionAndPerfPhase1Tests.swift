import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import LocalOCRCore

@Suite("v2.2.0 Phase 1: Motion System & Performance")
struct MotionAndPerfPhase1Tests {
    @Test("DS.Motion resolves animations honoring Reduce Motion")
    func motionResolve() {
        let normalResolved = DS.Motion.resolve(DS.Motion.snappy, reduceMotion: false)
        let reducedResolved = DS.Motion.resolve(DS.Motion.snappy, reduceMotion: true)
        #expect(normalResolved != nil)
        #expect(reducedResolved != nil)

        #expect(DS.Motion.spatial(DS.Motion.smooth, reduceMotion: false) != nil)
        #expect(DS.Motion.spatial(DS.Motion.smooth, reduceMotion: true) == nil)
    }

    @MainActor
    @Test("ParallaxHoverStore resets previous active tile and honors .none style")
    func parallaxHoverStoreExclusiveActive() {
        let store = ParallaxHoverStore(hoverStyle: .appleTVParallax)
        let sz = CGSize(width: 200, height: 100)

        store.update(id: "card-a", point: CGPoint(x: 150, y: 25), size: sz)
        #expect(store.activeID == "card-a")
        #expect(store.state(for: "card-a").isHovered == true)
        #expect(store.state(for: "card-a").normX > 0.4)

        // Switching directly to card-b must immediately reset card-a.
        store.update(id: "card-b", point: CGPoint(x: 50, y: 75), size: sz)
        #expect(store.activeID == "card-b")
        #expect(store.state(for: "card-a").isHovered == false)
        #expect(store.state(for: "card-a").normX == 0)
        #expect(store.state(for: "card-a").normY == 0)
        #expect(store.state(for: "card-b").isHovered == true)

        store.hoverStyle = .none
        #expect(store.activeID == nil)
        #expect(store.state(for: "card-b").isHovered == false)

        store.hoverStyle = .glassHighlight
        store.update(id: "card-c", point: CGPoint(x: 180, y: 10), size: sz)
        #expect(store.state(for: "card-c").isHovered == true)
        #expect(store.state(for: "card-c").normX == 0)
        #expect(store.state(for: "card-c").normY == 0)
        store.clearAll()
        #expect(store.activeID == nil)
        #expect(store.state(for: "card-c").isHovered == false)
    }

    @MainActor
    @Test("AppSettings debounces high-frequency continuous writes and flushes immediately")
    func settingsDebouncedPersistence() {
        let suiteName = "picktype.phase1.debounce.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        // Isolated test suites default to immediate persistence (0ms).
        #expect(settings.persistenceDebounceMilliseconds == 0)
        settings.popoverCustomWidth = 444
        #expect(defaults.double(forKey: "localocr.popoverCustomWidth") == 444)

        // With debouncing enabled, writes defer until flushPendingWrites().
        settings.persistenceDebounceMilliseconds = 500
        settings.popoverCustomWidth = 512
        settings.whisperVADThreshold = 0.72
        #expect(defaults.double(forKey: "localocr.popoverCustomWidth") == 444)
        #expect(defaults.object(forKey: "localocr.whisperVADThreshold") == nil)

        settings.flushPendingWrites()
        #expect(defaults.double(forKey: "localocr.popoverCustomWidth") == 512)
        #expect(abs(defaults.double(forKey: "localocr.whisperVADThreshold") - 0.72) < 0.001)
    }

    @MainActor
    @Test("addInputsAsync scans nested directories off the main thread for all 4 queue services")
    func asyncDirectoryScanningAllQueues() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("picktype_async_scan_\(UUID().uuidString)", isDirectory: true)
        let nested = root.appendingPathComponent("sub/deep", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let imgURL = root.appendingPathComponent("page1.png")
        let pdfURL = nested.appendingPathComponent("scan.pdf")
        let mp4URL = nested.appendingPathComponent("clip.mp4")
        let srtURL = root.appendingPathComponent("notes.srt")
        let mdURL = nested.appendingPathComponent("readme.md")
        let rtfdURL = root.appendingPathComponent("bundle.rtfd", isDirectory: true)
        try fm.createDirectory(at: rtfdURL, withIntermediateDirectories: true)
        try Data([0x89, 0x50]).write(to: imgURL)
        try Data("%PDF".utf8).write(to: pdfURL)
        try Data([0x00, 0x01]).write(to: mp4URL)
        try Data("1\n00:00:00,000 --> 00:00:01,000\nHi\n".utf8).write(to: srtURL)
        try Data("# Hello".utf8).write(to: mdURL)
        try Data("{\\rtf1 Hi}".utf8).write(to: rtfdURL.appendingPathComponent("TXT.rtf"))

        let suiteName = "picktype.phase1.scan.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let mlx = MLXServerManager(settings: settings)

        let batch = BatchOCRManager(settings: settings, mlxManager: mlx)
        await withCheckedContinuation { cont in
            batch.addInputsAsync([root, root]) { cont.resume() }
        }
        #expect(batch.items.count == 2)
        #expect(Set(batch.items.map(\.fileName)) == Set(["page1.png", "scan.pdf"]))

        let subs = SubtitleManager(settings: settings, mlxManager: mlx)
        await withCheckedContinuation { cont in
            subs.addInputsAsync([root, root], autoStart: false) { cont.resume() }
        }
        #expect(subs.items.count == 2)
        #expect(Set(subs.items.map(\.fileName)) == Set(["clip.mp4", "notes.srt"]))

        let media = MediaConverterService(defaults: defaults)
        await withCheckedContinuation { cont in
            media.addInputsAsync([root, root]) { cont.resume() }
        }
        #expect(media.items.count == 1)
        #expect(media.items.first?.inputURL.lastPathComponent == "clip.mp4")

        let docs = DocumentConverterService(defaults: defaults)
        await withCheckedContinuation { cont in
            docs.addInputsAsync([root, rtfdURL]) { cont.resume() }
        }
        #expect(docs.items.count == 3)
        #expect(Set(docs.items.map { $0.inputURL.lastPathComponent }) == Set(["scan.pdf", "readme.md", "bundle.rtfd"]))
    }
}
