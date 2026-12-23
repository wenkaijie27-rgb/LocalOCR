import AppKit
import Foundation
import SwiftUI
import Testing
@testable import LocalOCRCore

/// Layout, contrast and snapshots for the readout panel, the option buttons and the card header with a subtitle
/// and a trailing control (`.agents/rules/macos-swiftui-hig.md` §5). Same widths, schemes and languages as
/// `DesignSystemLayoutTests`; snapshots are `readout-options-*.png` in `LocalOCR/Tests/Snapshots`.
@MainActor
@Suite("Readouts and option buttons", .serialized)
struct ReadoutAndOptionLayoutTests {
    typealias Lang = DesignSystemLayoutTests.Lang

    enum Mode: Hashable { case system, light, dark }

    struct Copy {
        let title, subtitle, action, path, pathValue, disk, diskValue, ready, readyValue, choice: String
        let options: [String]
    }

    static func copy(_ lang: Lang) -> Copy {
        switch lang {
        case .zh:
            Copy(title: "局域网服务", subtitle: "同一 Wi-Fi 下的设备用浏览器上传文件", action: "检查更新",
                 path: "模型文件夹", pathValue: "/Users/someone/OCR/models/hub/models--org--a-rather-long-model-name",
                 disk: "已占用", diskValue: "3.4 GB · 12 个模型，2 个旧版本", ready: "音轨提取（FFmpeg）", readyValue: "已就绪",
                 choice: "外观模式", options: ["跟随系统", "浅色", "深色"])
        case .en:
            Copy(title: "LAN service", subtitle: "Devices on the same Wi-Fi upload files from a browser", action: "Check now",
                 path: "Model folder", pathValue: "/Users/someone/OCR/models/hub/models--org--a-rather-long-model-name",
                 disk: "Disk use", diskValue: "3.4 GB · 12 models, 2 previous versions", ready: "Audio extraction (FFmpeg)", readyValue: "Ready",
                 choice: "Proofread with a language model", options: ["Follow the system", "Only when I ask", "Every time"])
        }
    }

    final class Choice { var value: Mode = .light }

    struct Fixture: View {
        let copy: Copy
        let choice: Choice
        var body: some View {
            SettingsCard(copy.title, subtitle: copy.subtitle, accessory: {
                Capsule().fill(Color.secondary.opacity(0.3)).frame(width: 72, height: 20)
            }) {
                ReadoutPanel {
                    ReadoutRow(copy.path, value: copy.pathValue, monospaced: true)
                    ReadoutRow(copy.disk, value: copy.diskValue)
                    ReadoutRow(copy.ready, status: copy.readyValue, ok: true)
                }
                SettingsRow(copy.choice) {
                    OptionButtons(copy.choice, options: [
                        .init(Mode.system, copy.options[0], systemImage: "circle.lefthalf.filled"),
                        .init(Mode.light, copy.options[1]),
                        .init(Mode.dark, copy.options[2]),
                    ], selection: Binding(get: { choice.value }, set: { choice.value = $0 }))
                }
            }
            .padding(DS.Space.l)
        }
    }

    func layout(width: CGFloat, scheme: ColorScheme, lang: Lang) -> (LayoutProbe, CGSize) {
        let probe = LayoutProbe()
        let root = Fixture(copy: Self.copy(lang), choice: Choice())
            .frame(width: width)
            .coordinateSpace(.named(LayoutProbe.space))
            .environment(\.layoutProbe, probe)
            .environment(\.colorScheme, scheme)
        let host = NSHostingView(rootView: root)
        let size = host.fittingSize
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        return (probe, size)
    }

    @Test(arguments: 0..<DesignSystemLayoutTests.cases.count)
    func noOverlapNoOverflow(index: Int) throws {
        let (width, scheme, lang) = DesignSystemLayoutTests.cases[index]
        let (probe, size) = layout(width: width, scheme: scheme, lang: lang)
        let where_ = "width \(Int(width)), \(scheme), \(lang)"

        // Header: subtitle under the title, the trailing control clear of both.
        let title = try #require(probe.frames("card.title").first)
        let subtitle = try #require(probe.frames("card.subtitle").first)
        let accessory = try #require(probe.frames("card.accessory").first)
        #expect(subtitle.minY >= title.maxY - 0.5, "subtitle overlaps the title (\(where_))")
        #expect(subtitle.width <= DS.helpMaxWidth + 0.5)
        #expect(max(title.maxX, subtitle.maxX) + DS.Space.s - 0.5 <= accessory.minX, "header text runs into the trailing control (\(where_))")
        let content = try #require(probe.frames("card.content").first)
        #expect(content.minY - max(subtitle.maxY, accessory.maxY) >= DS.Space.m - 0.5, "card content glued to the header (\(where_))")

        // Readout: every label left of its value, panel inside the card.
        let labels = probe.frames("readout.label"), values = probe.frames("readout.value")
        #expect(labels.count == 3 && values.count == 3)
        for (l, v) in zip(labels.sorted { $0.minY < $1.minY }, values.sorted { $0.minY < $1.minY }) {
            #expect(l.maxX + DS.Space.m - 0.5 <= v.minX, "readout label runs into its value (\(where_))")
        }
        let panel = try #require(probe.frames("readout.panel").first)
        #expect(panel.minX >= content.minX - 0.5 && panel.maxX <= content.maxX + 0.5, "readout panel spills out of the card (\(where_))")

        // Options: none overlaps another, all inside the card; they wrap rather than run out.
        let buttons = probe.frames("option.button")
        #expect(buttons.count == 3)
        for (i, a) in buttons.enumerated() {
            for b in buttons.dropFirst(i + 1) {
                #expect(!a.insetBy(dx: 0.5, dy: 0.5).intersects(b), "option buttons overlap (\(where_))")
            }
            #expect(a.height >= 22, "option button too short to click (\(a.height)pt, \(where_))")
        }
        let label = try #require(probe.frames("row.label").first)
        let group = try #require(probe.frames("option.group").first)
        #expect(label.maxX + DS.Space.m - 0.5 <= group.minX, "row label runs into the options (\(where_))")

        for entry in probe.entries {
            #expect(entry.frame.minX >= -0.5 && entry.frame.maxX <= size.width + 0.5, "\(entry.name) spills out horizontally (\(entry.frame), \(where_))")
        }
    }

    /// The selected option's text reads at 4.5:1 or better for every system accent, yellow above all, in both modes.
    @Test func selectedOptionTextContrast() {
        let accents: [NSColor] = [.systemYellow, .systemOrange, .systemGreen, .systemBlue, .systemPurple, .systemPink, .systemRed, .systemGray, .controlAccentColor]
        for dark in [false, true] {
            let window: NSColor = dark ? NSColor(srgbRed: 0.16, green: 0.16, blue: 0.16, alpha: 1) : NSColor(srgbRed: 0.93, green: 0.93, blue: 0.93, alpha: 1)
            let card = DS.composite(dark ? .white : .black, opacity: DS.Surface.fill, over: window)
            for accent in accents {
                let fill = DS.composite(accent, opacity: DS.optionSelectedFill, over: card)
                let text = DS.optionSelectedText(accent: accent, dark: dark)
                let ratio = DS.contrastRatio(text, fill)
                #expect(ratio >= 4.5, "\(accent) \(dark ? "dark" : "light"): \(String(format: "%.2f", ratio)):1")
            }
        }
        // Plain yellow text on that fill would fail; this is why the text is darkened.
        let light = DS.composite(.black, opacity: DS.Surface.fill, over: NSColor(srgbRed: 0.93, green: 0.93, blue: 0.93, alpha: 1))
        #expect(DS.contrastRatio(.systemYellow, DS.composite(.systemYellow, opacity: DS.optionSelectedFill, over: light)) < 4.5)
    }

    // MARK: Snapshots

    func render(width: CGFloat, scheme: ColorScheme, lang: Lang) -> CGImage? {
        let view = Fixture(copy: Self.copy(lang), choice: Choice())
            .frame(width: width)
            .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.96))
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        // Draw under the matching AppKit appearance too, so dynamic system colors (text, accent) resolve for it.
        var image: CGImage?
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            _ = renderer.cgImage
            image = renderer.cgImage
        }
        return image
    }

    @Test(arguments: 0..<DesignSystemLayoutTests.cases.count)
    func snapshotMatches(index: Int) throws {
        let (width, scheme, lang) = DesignSystemLayoutTests.cases[index]
        let name = "readout-options-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(lang.rawValue).png"
        let url = DesignSystemLayoutTests.snapshotDir.appendingPathComponent(name)
        let image = try #require(render(width: width, scheme: scheme, lang: lang))
        let pixels = DesignSystemLayoutTests.rgba(image)
        #expect(Set(stride(from: 0, to: pixels.count, by: 4 * 97).map { pixels[$0] }).count > 3, "\(name) rendered blank")
        if scheme == .dark {
            // Text must show on the dark card: some pixels far brighter than the background.
            let bright = stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 200 && pixels[$0 + 1] > 200 && pixels[$0 + 2] > 200 }.count
            #expect(bright > 200, "\(name): no light text on the dark card")
        }
        let record = ProcessInfo.processInfo.environment["UPDATE_SNAPSHOTS"] == "1" || !FileManager.default.fileExists(atPath: url.path)
        if record {
            try FileManager.default.createDirectory(at: DesignSystemLayoutTests.snapshotDir, withIntermediateDirectories: true)
            try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: url)
            return
        }
        let old = try #require(NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(old.width == image.width && old.height == image.height, "\(name): size changed; re-record with UPDATE_SNAPSHOTS=1 if intended")
        guard old.width == image.width, old.height == image.height else { return }
        let a = DesignSystemLayoutTests.rgba(old), b = DesignSystemLayoutTests.rgba(image)
        var differing = 0
        for i in stride(from: 0, to: a.count, by: 4) where (0..<3).contains(where: { abs(Int(a[i + $0]) - Int(b[i + $0])) > 24 }) {
            differing += 1
        }
        #expect(Double(differing) / Double(image.width * image.height) < 0.005, "\(name) changed; re-record with UPDATE_SNAPSHOTS=1 if intended")
    }
}
