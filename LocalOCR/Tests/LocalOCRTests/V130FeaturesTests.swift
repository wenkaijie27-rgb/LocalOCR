import AppKit
import Carbon
import CoreGraphics
import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v1.3.0 Color Picker, Scroll Capture, Multi-HotKey & WYSIWYG Popover Tests")
struct V130FeaturesTests {
    @Test("PickedColor converts sRGB colors accurately into HEX, RGB, HSL, and SwiftUI code")
    func pickedColorFormatting() {
        let color = PickedColor(red: 0x5D, green: 0x5F, blue: 0x79)
        #expect(color.hexString == "#5D5F79")
        #expect(color.rgbString == "rgb(93, 95, 121)")
        #expect(color.hslString == "hsl(236, 13%, 42%)")
        #expect(color.formatted(as: .hex) == "#5D5F79")
        #expect(color.formatted(as: .swiftUI).hasPrefix("Color(red: 0.36"))

        let nsColor = NSColor(srgbRed: 93.0 / 255.0, green: 95.0 / 255.0, blue: 121.0 / 255.0, alpha: 1.0)
        let converted = PickedColor.from(nsColor: nsColor)
        #expect(converted?.hexString == "#5D5F79")
    }

    @Test("HotKeyManager supports concurrent multi-action hotkeys and rejects cross-action duplicates")
    @MainActor
    func multiHotKeyConflictPrevention() {
        let mgr = HotKeyManager()
        defer { mgr.unregister() }

        let b1 = HotKeyBinding(keyCode: UInt32(kVK_ANSI_7), carbonModifiers: UInt32(cmdKey | optionKey | controlKey))
        let b2 = HotKeyBinding(keyCode: UInt32(kVK_ANSI_8), carbonModifiers: UInt32(cmdKey | optionKey | controlKey))

        let ok1 = mgr.register(action: .screenshotOCR, binding: b1) {}
        let conflict = mgr.register(action: .colorPicker, binding: b1) {}
        let ok2 = mgr.register(action: .colorPicker, binding: b2) {}

        #expect(ok1)
        #expect(!conflict)
        #expect(ok2)
        #expect(mgr.binding(for: .screenshotOCR) == b1)
        #expect(mgr.binding(for: .colorPicker) == b2)
    }

    @Test("AppSettings v1.3.0 persists color, scroll capture, multi-hotkey, and widget S/M/L sizes")
    @MainActor
    func appSettingsV130Persistence() {
        let suite = "localocr.v130.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Failed to create UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.popoverWidgets.contains(.colorPicker))
        #expect(settings.popoverWidgets.contains(.scrollCapture))
        #expect(settings.litePopoverWidgets.contains(.colorPicker))
        #expect(settings.litePopoverWidgets.contains(.scrollCapture))
        #expect(settings.scrollCaptureIncludeShadow == true)
        #expect(settings.scrollCaptureAutoOCR == true)

        let customColorKey = HotKeyBinding(keyCode: UInt32(kVK_ANSI_P), carbonModifiers: UInt32(optionKey | shiftKey))
        let customScrollKey = HotKeyBinding(keyCode: UInt32(kVK_ANSI_J), carbonModifiers: UInt32(optionKey | shiftKey))
        settings.colorPickerHotKey = customColorKey
        settings.scrollCaptureHotKey = customScrollKey
        settings.colorCopyFormat = .hsl
        settings.scrollCaptureIncludeShadow = false
        settings.scrollCaptureOutputDir = "/tmp/scroll_exports"
        settings.scrollCaptureExportFormats = [.png, .pdf, .markdown]
        settings.setWidgetSize(.large, for: .colorPicker)
        settings.setWidgetSize(.large, for: .scrollCapture, isLite: true)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.colorPickerHotKey == customColorKey)
        #expect(reloaded.scrollCaptureHotKey == customScrollKey)
        #expect(reloaded.colorCopyFormat == .hsl)
        #expect(reloaded.scrollCaptureIncludeShadow == false)
        #expect(reloaded.scrollCaptureOutputDir == "/tmp/scroll_exports")
        #expect(reloaded.scrollCaptureExportFormats == [.png, .pdf, .markdown])
        #expect(reloaded.widgetSize(for: .colorPicker) == .large)
        #expect(reloaded.widgetSize(for: .scrollCapture, isLite: true) == .large)
    }

    @Test("ScrollStitchEngine filters sticky header/footer bars, stitches scrolled frames accurately, and rejects random jump frames")
    func scrollStitchEngineStickyBarsAndLostTracking() throws {
        // Virtual scrollable document: width 320, sticky top 40px, dynamic content 760px, sticky bottom 30px
        let width = 320
        let frameHeight = 300
        let stickyTop = 40
        let stickyBottom = 30
        let dynWindow = frameHeight - stickyTop - stickyBottom // 230px

        func makeSyntheticFrame(scrollOffsetY: Int, noiseSeed: Int? = nil) throws -> CGImage {
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = CGContext(
                data: nil,
                width: width,
                height: frameHeight,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: frameHeight))

            if let seed = noiseSeed {
                // Deliberately unmatched noisy checkerboard for lost-tracking test
                for r in 0..<frameHeight where r % 7 == 0 {
                    ctx.setFillColor(CGColor(red: Double((r + seed) % 5) / 5.0, green: 0.2, blue: 0.3, alpha: 1))
                    ctx.fill(CGRect(x: 0, y: r, width: width, height: 4))
                }
                return ctx.makeImage()!
            }

            // Dynamic scrolled bands drawn inside middle viewport
            for bandY in stride(from: 0, to: 800, by: 28) {
                let topDownY = stickyTop + (bandY - scrollOffsetY)
                if topDownY + 18 <= stickyTop || topDownY >= (frameHeight - stickyBottom) { continue }
                let cgY = frameHeight - topDownY - 14
                let r = CGFloat(((bandY / 28) * 37) % 100) / 110.0
                let g = CGFloat(((bandY / 28) * 61) % 100) / 110.0
                ctx.setFillColor(CGColor(red: r, green: g, blue: 0.72, alpha: 1))
                let barW = 120 + ((bandY / 28) * 23) % 170
                ctx.fill(CGRect(x: 16, y: cgY, width: barW, height: 12))
            }

            // Fixed sticky header (top 40px -> CG top y = frameHeight - stickyTop)
            ctx.setFillColor(CGColor(red: 0.14, green: 0.16, blue: 0.22, alpha: 1))
            ctx.fill(CGRect(x: 0, y: frameHeight - stickyTop, width: width, height: stickyTop))

            // Fixed sticky footer (bottom 30px -> CG bottom y = 0)
            ctx.setFillColor(CGColor(red: 0.18, green: 0.18, blue: 0.24, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: stickyBottom))

            return ctx.makeImage()!
        }

        let engine = ScrollStitchEngine()
        let f0 = try makeSyntheticFrame(scrollOffsetY: 0)
        let f1 = try makeSyntheticFrame(scrollOffsetY: 90)
        let f2 = try makeSyntheticFrame(scrollOffsetY: 180)
        let bad = try makeSyntheticFrame(scrollOffsetY: 0, noiseSeed: 3)

        let u0 = engine.ingest(frame: f0)
        #expect(u0 == .initialized(width: width, height: frameHeight))

        let u1 = engine.ingest(frame: f1)
        guard case .appended(let d1, let h1, let st1, let sb1) = u1 else {
            Issue.record("Expected .appended for f1, got \(u1)")
            return
        }
        #expect(abs(d1 - 90) <= 6)
        #expect(st1 >= 24 && sb1 >= 18)
        #expect(abs(h1 - (frameHeight + 90)) <= 6)

        let u2 = engine.ingest(frame: f2)
        guard case .appended(let d2, let h2, _, _) = u2 else {
            Issue.record("Expected .appended for f2, got \(u2)")
            return
        }
        #expect(abs(d2 - 90) <= 6)
        #expect(abs(h2 - (frameHeight + 180)) <= 10)
        _ = dynWindow

        // Random uncorrelated frame must return .lostTracking without growing canvas
        let uBad = engine.ingest(frame: bad)
        #expect(uBad == .lostTracking)
        #expect(engine.currentTotalHeight == h2)

        let stitched = engine.buildStitchedImage()
        #expect(stitched?.width == width)
        #expect(stitched?.height == h2)
    }

    @Test("ScrollCaptureRenderer crops, adds native macOS drop shadow, merges OCR chunks, and exports all formats")
    func scrollCaptureRendererCropShadowMergeAndExport() throws {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: 300,
            height: 600,
            bitsPerComponent: 8,
            bytesPerRow: 300 * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 600))
        let img = ctx.makeImage()!

        let insets = ScrollCropInsets(top: 0.1, bottom: 0.1, left: 0.0, right: 0.0)
        let cropped = ScrollCaptureRenderer.crop(img, insets: insets)
        #expect(cropped?.width == 300)
        #expect(cropped?.height == 480)

        let shadowed = ScrollCaptureRenderer.applyNativeMacShadow(to: cropped!, padding: 34)
        #expect(shadowed?.width == 368)
        #expect(shadowed?.height == 548)

        let chunks = [
            ScrollOCRChunk(startY: 0, endY: 250, text: "Line 1\nLine 2\nLine 3"),
            ScrollOCRChunk(startY: 200, endY: 450, text: "Line 2\nLine 3\nLine 4\nLine 5"),
            ScrollOCRChunk(startY: 460, endY: 600, text: "Footer Line"),
        ]
        let merged = ScrollCaptureRenderer.mergeOCRChunks(chunks, keptPixelRange: 50...440)
        #expect(merged == "Line 1\nLine 2\nLine 3\nLine 4\nLine 5")

        let outDir = FileManager.default.temporaryDirectory.appendingPathComponent("localocr_scroll_export_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outDir) }

        let written = try ScrollCaptureRenderer.export(
            stitchedImage: img,
            includeShadow: true,
            cropInsets: insets,
            formats: [.png, .jpeg, .heic, .pdf, .markdown],
            outputDirectory: outDir,
            baseName: "unit_scroll",
            markdownText: merged
        )
        #expect(written.count >= 4) // PNG, JPEG, PDF, MD (+ HEIC if supported on runner)
        #expect(written.contains(where: { $0.lastPathComponent == "unit_scroll.png" }))
        #expect(written.contains(where: { $0.lastPathComponent == "unit_scroll.jpg" }))
        #expect(written.contains(where: { $0.lastPathComponent == "unit_scroll.pdf" }))
        #expect(written.contains(where: { $0.lastPathComponent == "unit_scroll.md" }))
        for url in written {
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test("PixelSnapshotBuffer maps AppKit Retina coordinates to exact top-left/bottom-right pixels and crops loupe grid")
    func pixelSnapshotBufferSamplingAndCrop() throws {
        // 40x40 pixel backing buffer for a 20x20 pt Retina (2x) screen at (100, 200)
        let w = 40
        let h = 40
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Top-left quadrant in CoreGraphics user space is x in 0..<20, y in 20..<40 (pure sRGB red)
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.0, blue: 0.0, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 20, width: 20, height: 20))
        // Bottom-right quadrant in CoreGraphics user space is x in 20..<40, y in 0..<20 (pure sRGB blue)
        ctx.setFillColor(CGColor(srgbRed: 0.0, green: 0.0, blue: 1.0, alpha: 1.0))
        ctx.fill(CGRect(x: 20, y: 0, width: 20, height: 20))
        // Remaining quadrants green
        ctx.setFillColor(CGColor(srgbRed: 0.0, green: 1.0, blue: 0.0, alpha: 1.0))
        ctx.fill(CGRect(x: 20, y: 20, width: 20, height: 20))
        ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))

        let cg = try #require(ctx.makeImage())
        let frame = CGRect(x: 100, y: 200, width: 20, height: 20)
        let buf = try #require(PixelSnapshotBuffer(cgImage: cg, screenFrame: frame, backingScale: 2.0))

        // AppKit top-left: near (102, 218) -> red
        let topLeftColor = try #require(buf.sampleColor(atScreenPoint: CGPoint(x: 102, y: 218)))
        #expect(topLeftColor.hexString == "#FF0000")

        // AppKit bottom-right: near (118, 202) -> blue
        let bottomRightColor = try #require(buf.sampleColor(atScreenPoint: CGPoint(x: 118, y: 202)))
        #expect(bottomRightColor.hexString == "#0000FF")

        // Cropping near edge still produces exact 13x13 grid
        let grid = try #require(buf.cropPixelGrid(aroundScreenPoint: CGPoint(x: 100.2, y: 219.8), gridSize: 13))
        #expect(grid.width == 13)
        #expect(grid.height == 13)
    }

    @Test("PopoverStudioState handles 1:1 resize without runaway, magnetic reorder, library drop-in, and drag-out removal")
    @MainActor
    func popoverStudioMagneticAndResizeState() {
        let studio = PopoverStudioState()
        let initial: [PopoverWidgetID] = [.captureHero, .scrollCapture, .colorPicker]
        studio.syncFromSettings(widgets: initial, width: 380, height: 480)

        // 1:1 resize without cumulative runaway across multiple frames of a single drag
        studio.updateResize(translationWidth: 10, translationHeight: 0, minW: 280, maxW: 620, minH: 280, maxH: 580, adjustWidth: true, adjustHeight: false)
        studio.updateResize(translationWidth: 20, translationHeight: 0, minW: 280, maxW: 620, minH: 280, maxH: 580, adjustWidth: true, adjustHeight: false)
        studio.updateResize(translationWidth: 45, translationHeight: 0, minW: 280, maxW: 620, minH: 280, maxH: 580, adjustWidth: true, adjustHeight: false)
        #expect(studio.liveWidth == 425)
        let committedSize = studio.endResize()
        #expect(committedSize.width == 425)

        // Set up vertical slot geometry for magnetic reorder
        studio.popoverFrame = CGRect(x: 40, y: 40, width: 360, height: 460)
        studio.setSlotFrame(CGRect(x: 56, y: 80, width: 320, height: 60), for: .captureHero)     // midY = 110
        studio.setSlotFrame(CGRect(x: 56, y: 150, width: 320, height: 60), for: .scrollCapture)  // midY = 180
        studio.setSlotFrame(CGRect(x: 56, y: 220, width: 320, height: 60), for: .colorPicker)    // midY = 250

        // Dragging captureHero down past scrollCapture & colorPicker magnetically reorders it to the bottom
        studio.beginDrag(widget: .captureHero, origin: .popover, location: CGPoint(x: 150, y: 110), currentWidgets: initial)
        studio.updateDrag(location: CGPoint(x: 150, y: 265))
        #expect(studio.liveWidgets == [.scrollCapture, .colorPicker, .captureHero])
        let afterReorder = studio.endDrag()
        #expect(afterReorder == [.scrollCapture, .colorPicker, .captureHero])

        // Dragging from library into popover inserts tentatively, and dragging back out collapses it cleanly
        studio.beginDrag(widget: .recentHistory, origin: .library, location: CGPoint(x: 520, y: 200), currentWidgets: afterReorder)
        #expect(!studio.liveWidgets.contains(.recentHistory))
        studio.updateDrag(location: CGPoint(x: 150, y: 120))
        #expect(studio.liveWidgets.contains(.recentHistory))
        studio.updateDrag(location: CGPoint(x: 520, y: 200))
        #expect(!studio.liveWidgets.contains(.recentHistory))
        _ = studio.endDrag()

        // Dragging a popover widget well outside the popover marks isOutsideToRemove and removes on drop
        studio.beginDrag(widget: .colorPicker, origin: .popover, location: CGPoint(x: 150, y: 180), currentWidgets: afterReorder)
        studio.updateDrag(location: CGPoint(x: 560, y: 260))
        #expect(studio.isOutsideToRemove)
        let afterRemove = studio.endDrag()
        #expect(afterRemove == [.scrollCapture, .captureHero])
    }

    @Test("ControlCenterGridLayout packs 2x1 and 1x1 tiles side-by-side and reflows responsively across 3-6 columns")
    func controlCenterGridPackingAndReflow() {
        #expect(PopoverWidgetSpan.gridColumns(forContentWidth: 290) == 3)
        #expect(PopoverWidgetSpan.gridColumns(forContentWidth: 360) == 4)
        #expect(PopoverWidgetSpan.gridColumns(forContentWidth: 480) == 5)
        #expect(PopoverWidgetSpan.gridColumns(forContentWidth: 580) == 6)

        // Differentiated span rules: action tiles max out at 3x2, strips/panels enforce wide minimum & full-width snapping
        #expect(PopoverWidgetID.captureHero.isActionTile)
        #expect(PopoverWidgetID.colorPicker.isActionTile)
        #expect(PopoverWidgetID.captureHero.maxSpan == PopoverWidgetSpan(cols: 3, rows: 2))
        let clampedAction = PopoverWidgetSpan(cols: 6, rows: 4).clamped(
            minSpan: PopoverWidgetID.colorPicker.minSpan,
            maxSpan: PopoverWidgetID.colorPicker.maxSpan
        )
        #expect(clampedAction == PopoverWidgetSpan(cols: 3, rows: 2))
        #expect(PopoverWidgetID.latestResult.snapsToFullWidthAtMaxCols)
        #expect(PopoverWidgetID.latestResult.minSpan.cols >= 3)
        #expect(PopoverWidgetID.latestResult.minSpan.rows >= 2)
        #expect(PopoverWidgetID.translationControls.snapsToFullWidthAtMaxCols)

        // [2x1, 1x1, 1x1] fits all on row 0 in a 4-column grid with strict ControlCenterGridMetrics (76pt row & 10pt gutter)
        let spans: [PopoverWidgetSpan] = [
            PopoverWidgetSpan(cols: 2, rows: 1),
            PopoverWidgetSpan(cols: 1, rows: 1),
            PopoverWidgetSpan(cols: 1, rows: 1),
        ]
        for colCount in 3...6 {
            let m = ControlCenterGridMetrics(availableWidth: CGFloat(colCount) * 86, columns: colCount, rowHeight: 76, spacing: 10)
            let s11 = m.size(for: PopoverWidgetSpan(cols: 1, rows: 1))
            let s21 = m.size(for: PopoverWidgetSpan(cols: 2, rows: 1))
            let s12 = m.size(for: PopoverWidgetSpan(cols: 1, rows: 2))
            #expect(s11.height == 76)
            #expect(abs(s21.width - (s11.width * 2 + 10)) < 0.001)
            #expect(abs(s12.height - (s11.height * 2 + 10)) < 0.001)
        }
        let (rects4, height4) = ControlCenterGridLayout.computePlacements(
            spans: spans,
            columns: 4,
            availableWidth: 350,
            rowHeight: 76,
            spacing: 10
        )
        #expect(rects4.count == 3)
        #expect(abs(rects4[0].minY - 0) < 0.01)
        #expect(abs(rects4[1].minY - 0) < 0.01)
        #expect(abs(rects4[2].minY - 0) < 0.01)
        #expect(abs((rects4[1].minX - rects4[0].maxX) - 10) < 0.01)
        #expect(abs((rects4[2].minX - rects4[1].maxX) - 10) < 0.01)
        #expect(abs(rects4[1].width - rects4[2].width) < 0.001)
        #expect(abs(rects4[0].width - (rects4[1].width * 2 + 10)) < 0.001)
        #expect(abs(height4 - 76) < 0.01)

        // Same [2x1, 1x1, 1x1] in a 3-column slender grid packs the 3rd item onto row 1!
        let (rects3, height3) = ControlCenterGridLayout.computePlacements(
            spans: spans,
            columns: 3,
            availableWidth: 260,
            rowHeight: 76,
            spacing: 10
        )
        #expect(rects3[1].minY == 0)
        #expect(abs(rects3[2].minY - 86) < 0.01)
        #expect(abs((rects3[2].minY - rects3[0].maxY) - 10) < 0.01)
        #expect(abs(height3 - (76 * 2 + 10)) < 0.01)

        // A 2x2 hero card followed by two 1x1 buttons packs both 1x1s into rows 0 & 1 cleanly on the right
        let mixedSpans = [
            PopoverWidgetSpan(cols: 2, rows: 2),
            PopoverWidgetSpan(cols: 1, rows: 1),
            PopoverWidgetSpan(cols: 1, rows: 1),
            PopoverWidgetSpan(cols: 1, rows: 1),
        ]
        let (rectsMixed, heightMixed) = ControlCenterGridLayout.computePlacements(
            spans: mixedSpans,
            columns: 4,
            availableWidth: 350,
            rowHeight: 76,
            spacing: 10
        )
        #expect(abs(rectsMixed[1].minY - 0) < 0.01)
        #expect(abs(rectsMixed[2].minY - 0) < 0.01)
        #expect(abs(rectsMixed[3].minY - 86) < 0.01)
        #expect(rectsMixed[3].minX > rectsMixed[0].maxX)
        #expect(abs(heightMixed - (76 * 2 + 10)) < 0.01)
    }

    @Test("PopoverStudioState supports corner-arc 2D tile resizing, 2D magnetic reordering, and AppSettings span persistence")
    @MainActor
    func popoverStudioCornerArcResizeAndSpanPersistence() {
        let suite = "localocr.v130.spans.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Failed to create UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.widgetSpan(for: .colorPicker) == PopoverWidgetSpan(cols: 1, rows: 1))
        #expect(settings.widgetSpan(for: .captureHero) == PopoverWidgetSpan(cols: 2, rows: 1))

        settings.setWidgetSpan(PopoverWidgetSpan(cols: 2, rows: 2), for: .colorPicker)
        settings.setWidgetSpan(PopoverWidgetSpan(cols: 1, rows: 1), for: .captureHero, isLite: true)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.widgetSpan(for: .colorPicker) == PopoverWidgetSpan(cols: 2, rows: 2))
        #expect(reloaded.widgetSpan(for: .captureHero, isLite: true) == PopoverWidgetSpan(cols: 1, rows: 1))

        let studio = PopoverStudioState()
        studio.beginTileResize(
            widget: .colorPicker,
            initialSpan: PopoverWidgetSpan(cols: 1, rows: 1),
            cellWidth: 80,
            rowHeight: 72,
            spacing: 10,
            gridColumns: 4
        )
        studio.updateTileResize(translation: CGSize(width: 95, height: 85))
        let res = studio.endTileResize()
        #expect(res?.widget == .colorPicker)
        #expect(res?.span == PopoverWidgetSpan(cols: 2, rows: 2))

        // Full-width snapping strips normalize to cols = 6 when stretched to the active grid edge
        studio.beginTileResize(
            widget: .translationControls,
            initialSpan: PopoverWidgetSpan(cols: 3, rows: 1),
            cellWidth: 80,
            rowHeight: 72,
            spacing: 10,
            gridColumns: 4
        )
        studio.updateTileResize(translation: CGSize(width: 95, height: 0))
        let snapRes = studio.endTileResize()
        #expect(snapRes?.widget == .translationControls)
        #expect(snapRes?.span == PopoverWidgetSpan(cols: 6, rows: 1))

        // Horizontal 2D magnetic swap along row 0
        studio.popoverFrame = CGRect(x: 20, y: 20, width: 360, height: 420)
        let rowWidgets: [PopoverWidgetID] = [.captureHero, .scrollCapture, .colorPicker]
        studio.setSlotFrame(CGRect(x: 34, y: 60, width: 160, height: 68), for: .captureHero)    // midX 114
        studio.setSlotFrame(CGRect(x: 203, y: 60, width: 76, height: 68), for: .scrollCapture)  // midX 241
        studio.setSlotFrame(CGRect(x: 288, y: 60, width: 76, height: 68), for: .colorPicker)    // midX 326

        studio.beginDrag(widget: .colorPicker, origin: .popover, location: CGPoint(x: 326, y: 94), currentWidgets: rowWidgets)
        studio.updateDrag(location: CGPoint(x: 215, y: 94))
        #expect(studio.liveWidgets == [.captureHero, .colorPicker, .scrollCapture])
        _ = studio.endDrag()
    }

    @Test("MeetingRecorder persists mode/toggles cleanly and StereoPCMStreamMixer blends & clamps dual-track audio")
    @MainActor
    func meetingRecorderSettingsAndStereoMixer() {
        #expect(PopoverWidgetID.meetingRecorder.isActionTile)
        #expect(PopoverWidgetID.meetingRecorder.isLiteSupported)
        #expect(PopoverWidgetID.meetingRecorder.maxSpan == PopoverWidgetSpan(cols: 3, rows: 2))

        let suite = "localocr.v130.meeting.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Failed to create UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.meetingRecordingMode == .audioOnly)
        #expect(settings.meetingCaptureSystemAudio == true)
        #expect(settings.meetingCaptureMicrophone == true)

        settings.meetingRecordingMode = .audioAndVideo
        settings.meetingCaptureMicrophone = false
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.meetingRecordingMode == .audioAndVideo)
        #expect(reloaded.meetingCaptureMicrophone == false)

        let blended = StereoPCMStreamMixer.mix(
            system: [0.6, -0.8, 0.25],
            microphone: [0.7, -0.5, 0.1, 0.4]
        )
        #expect(blended.count == 4)
        #expect(blended[0] == 1.0)
        #expect(blended[1] == -1.0)
        #expect(abs(blended[2] - 0.35) < 0.0001)
        #expect(abs(blended[3] - 0.4) < 0.0001)
    }
}
