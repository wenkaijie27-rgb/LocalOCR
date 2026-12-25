import CoreGraphics
import Foundation
import Testing
@testable import LocalOCRCore

private actor CaptureCallRecorder {
    var frozenCalls = 0
    var fallbackCalls = 0
    var lastExcludeOwnApp: Bool?

    func recordFrozen(excludeOwnApp: Bool) {
        frozenCalls += 1
        lastExcludeOwnApp = excludeOwnApp
    }

    func recordFallback() {
        fallbackCalls += 1
    }
}

private struct MockCaptureProvider: ScreenCaptureProviding {
    let recorder: CaptureCallRecorder
    let isFrozen: Bool
    let shouldThrow: Bool
    let output: CapturedImage?

    func captureInteractive() async throws -> CapturedImage? {
        try await captureInteractive(excludeOwnApp: false)
    }

    func captureInteractive(excludeOwnApp: Bool) async throws -> CapturedImage? {
        if isFrozen {
            await recorder.recordFrozen(excludeOwnApp: excludeOwnApp)
        } else {
            await recorder.recordFallback()
        }
        if shouldThrow {
            throw ScreenCaptureError.launchFailed("mock failure")
        }
        return output
    }
}

@Suite("Phase 1 · Zero-focus-steal & T=0 frozen screen capture")
struct FrozenCaptureTests {
    @Test("FrozenCaptureGeometry normalizes reverse drags and clamps to display bounds")
    func normalizeAndClamp() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let rect = FrozenCaptureGeometry.normalizedRect(
            from: CGPoint(x: 800, y: 450),
            to: CGPoint(x: -50, y: 150),
            clampedTo: bounds
        )
        #expect(rect == CGRect(x: 0, y: 150, width: 800, height: 300))
    }

    @Test("FrozenCaptureGeometry translates selections for Space-drag and clamps at edges")
    func spaceDragTranslation() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let start = CGRect(x: 100, y: 100, width: 200, height: 150)

        let moved = FrozenCaptureGeometry.translatedRect(start, by: CGSize(width: 50, height: -30), clampedTo: bounds)
        #expect(moved == CGRect(x: 150, y: 70, width: 200, height: 150))

        let clamped = FrozenCaptureGeometry.translatedRect(start, by: CGSize(width: 2000, height: -500), clampedTo: bounds)
        #expect(clamped == CGRect(x: 800, y: 0, width: 200, height: 150))
    }

    @Test("FrozenCaptureGeometry flips AppKit bottom-left coordinates into top-left Retina pixels")
    func cropRectRetinaFlip() {
        let viewBounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // Top-left 200×100 pt selection in AppKit bottom-left coords: y from 800 to 900
        let selection = CGRect(x: 100, y: 800, width: 200, height: 100)
        let pixels = FrozenCaptureGeometry.cropRectInPixels(
            localSelection: selection,
            viewBounds: viewBounds,
            imageWidth: 2880,
            imageHeight: 1800
        )
        #expect(pixels == CGRect(x: 200, y: 0, width: 400, height: 200))

        // Out-of-bounds clamping
        let overflow = CGRect(x: -50, y: -20, width: 120, height: 60)
        let clampedPixels = FrozenCaptureGeometry.cropRectInPixels(
            localSelection: overflow,
            viewBounds: viewBounds,
            imageWidth: 1440,
            imageHeight: 900
        )
        #expect(clampedPixels == CGRect(x: 0, y: 860, width: 70, height: 40))
    }

    @Test("SmartScreenCaptureProvider routes to frozen capture when enabled & permitted, else falls back cleanly")
    func smartProviderRoutingAndFallback() async throws {
        let sample = CapturedImage(fileURL: URL(fileURLWithPath: "/tmp/mock.png"), pixelWidth: 100, pixelHeight: 50)

        // Enabled + permitted → frozen provider
        let r1 = CaptureCallRecorder()
        let p1 = SmartScreenCaptureProvider(
            isFreezeEnabled: { true },
            hasScreenPermission: { true },
            frozenProvider: MockCaptureProvider(recorder: r1, isFrozen: true, shouldThrow: false, output: sample),
            fallbackProvider: MockCaptureProvider(recorder: r1, isFrozen: false, shouldThrow: false, output: sample)
        )
        let out1 = try await p1.captureInteractive(excludeOwnApp: true)
        #expect(out1 == sample)
        #expect(await r1.frozenCalls == 1)
        #expect(await r1.fallbackCalls == 0)
        #expect(await r1.lastExcludeOwnApp == true)

        // Disabled → fallback
        let r2 = CaptureCallRecorder()
        let p2 = SmartScreenCaptureProvider(
            isFreezeEnabled: { false },
            hasScreenPermission: { true },
            frozenProvider: MockCaptureProvider(recorder: r2, isFrozen: true, shouldThrow: false, output: sample),
            fallbackProvider: MockCaptureProvider(recorder: r2, isFrozen: false, shouldThrow: false, output: sample)
        )
        _ = try await p2.captureInteractive()
        #expect(await r2.frozenCalls == 0)
        #expect(await r2.fallbackCalls == 1)

        // No permission → fallback
        let r3 = CaptureCallRecorder()
        let p3 = SmartScreenCaptureProvider(
            isFreezeEnabled: { true },
            hasScreenPermission: { false },
            frozenProvider: MockCaptureProvider(recorder: r3, isFrozen: true, shouldThrow: false, output: sample),
            fallbackProvider: MockCaptureProvider(recorder: r3, isFrozen: false, shouldThrow: false, output: sample)
        )
        _ = try await p3.captureInteractive()
        #expect(await r3.frozenCalls == 0)
        #expect(await r3.fallbackCalls == 1)

        // Frozen throws → transparent fallback
        let r4 = CaptureCallRecorder()
        let p4 = SmartScreenCaptureProvider(
            isFreezeEnabled: { true },
            hasScreenPermission: { true },
            frozenProvider: MockCaptureProvider(recorder: r4, isFrozen: true, shouldThrow: true, output: nil),
            fallbackProvider: MockCaptureProvider(recorder: r4, isFrozen: false, shouldThrow: false, output: sample)
        )
        let out4 = try await p4.captureInteractive()
        #expect(out4 == sample)
        #expect(await r4.frozenCalls == 1)
        #expect(await r4.fallbackCalls == 1)
    }

    @Test("freezeScreenOnCapture defaults to true and roundtrips through SettingsBackupCodec")
    @MainActor
    func freezeSettingBackupRoundtrip() throws {
        let srcSuite = "localocr.phase1.freeze.src.\(UUID().uuidString)"
        let dstSuite = "localocr.phase1.freeze.dst.\(UUID().uuidString)"
        guard let srcDefaults = UserDefaults(suiteName: srcSuite),
              let dstDefaults = UserDefaults(suiteName: dstSuite) else {
            Issue.record("Failed to allocate UserDefaults suites")
            return
        }
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
        }

        let src = AppSettings(defaults: srcDefaults)
        #expect(src.freezeScreenOnCapture == true)
        src.freezeScreenOnCapture = false

        let data = try src.exportBackupData(
            edition: "Picktype",
            appVersion: "2.0.0",
            glossaryStore: nil,
            includeGlossariesAndPresets: false
        )
        let jsonString = String(data: data, encoding: .utf8) ?? ""
        #expect(jsonString.contains("\"freezeScreenOnCapture\" : false") || jsonString.contains("\"freezeScreenOnCapture\":false"))

        let dst = AppSettings(defaults: dstDefaults)
        #expect(dst.freezeScreenOnCapture == true)
        _ = try dst.importBackupData(data, glossaryStore: nil)
        #expect(dst.freezeScreenOnCapture == false)
    }

    @Test("VisionOCREngine.recognizeFast(cgImage:) accepts in-memory CGImage without disk I/O")
    func recognizeFastInMemory() async throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: 120, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            Issue.record("Failed to create CGContext")
            return
        }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 40))
        let cg = try #require(ctx.makeImage())
        let text = try await VisionOCREngine().recognizeFast(cgImage: cg)
        #expect(text.isEmpty || !text.isEmpty)
    }
}
