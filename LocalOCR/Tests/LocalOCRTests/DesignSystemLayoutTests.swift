import AppKit
import Foundation
import SwiftUI
import Testing
@testable import LocalOCRCore

/// Layout checks for the shared components every page is built from (`.agents/rules/macos-swiftui-hig.md` §5).
/// Each fixture is laid out at the narrowest and a wide settings width, in light and dark, with Chinese and English copy,
/// and the recorded frames are checked for the mistakes that slipped in before: captions glued to bars,
/// labels running into their controls, help lines wider than they should be, content spilling out of the card.
/// Snapshot PNGs of the same fixtures live in `LocalOCR/Tests/Snapshots`; set `UPDATE_SNAPSHOTS=1` to re-record them.
@MainActor
@Suite("Design system layout", .serialized)
struct DesignSystemLayoutTests {
    enum Lang: String, CaseIterable { case zh, en }

    nonisolated static let widths: [CGFloat] = [440, 900]

    struct Copy {
        let cardTitle, cardInfo, rowTitle, rowHelp, rowInfo, quotaTitle, quotaValue, quotaCaption, status: String
    }

    static func copy(_ lang: Lang) -> Copy {
        switch lang {
        case .zh:
            Copy(cardTitle: "这次用的词", cardInfo: "这次会议、视频或文档里特有的人名、产品名和缩写。",
                 rowTitle: "这次用的词最多占", rowHelp: "用逗号、顿号或换行分开，每个词一块",
                 rowInfo: "竖线是这次用词的份额，剩下的名额留给常用领域词。",
                 quotaTitle: "字幕与会议转写", quotaValue: "约 30 / 180 token",
                 quotaCaption: "竖线是这次用词的份额（25%），剩下名额留给常用领域词", status: "有 3 个词放不下，会只用来纠错")
        case .en:
            Copy(cardTitle: "Terms for this session", cardInfo: "Names, products and abbreviations specific to this meeting, video or document.",
                 rowTitle: "Session terms may use up to", rowHelp: "Separate with commas, enumeration commas or new lines",
                 rowInfo: "The tick marks the session share; the rest of the quota goes to domain terms.",
                 quotaTitle: "Subtitles & meetings", quotaValue: "≈30 / 180 tokens",
                 quotaCaption: "The tick is the session share (25%); the rest goes to domain terms", status: "3 terms don't fit and are used for correction only")
        }
    }

    /// A card the way pages build one, with plain shapes standing in for AppKit controls so snapshots render.
    struct Fixture: View {
        let copy: Copy
        var body: some View {
            SettingsCard(copy.cardTitle, info: copy.cardInfo) {
                SettingsRow(copy.rowTitle, help: copy.rowHelp, info: copy.rowInfo) {
                    Capsule().fill(Color.accentColor).frame(width: 180, height: 6)
                }
                GroupDivider()
                QuotaBar(title: copy.quotaTitle, fraction: 0.17, marker: 0.25, valueText: copy.quotaValue, caption: copy.quotaCaption)
                StatusLine(copy.status, kind: .warning)
                HStack(spacing: DS.Space.xs) {
                    TagLabel("CC0")
                    TagLabel("2,437", color: .orange)
                }
            }
            .padding(DS.Space.l)
        }
    }

    /// Lays the fixture out in a real window-less hosting view and returns what the probe recorded.
    func layout(width: CGFloat, scheme: ColorScheme, lang: Lang) -> (LayoutProbe, CGSize) {
        let probe = LayoutProbe()
        let root = Fixture(copy: Self.copy(lang))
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

    nonisolated static let cases: [(CGFloat, ColorScheme, Lang)] = widths.flatMap { w in
        [ColorScheme.light, .dark].flatMap { s in Lang.allCases.map { (w, s, $0) } }
    }

    @Test(arguments: 0..<cases.count)
    func noGlueNoOverlapNoOverflow(index: Int) throws {
        let (width, scheme, lang) = Self.cases[index]
        let (probe, size) = layout(width: width, scheme: scheme, lang: lang)
        let where_ = "width \(Int(width)), \(scheme), \(lang)"

        let bar = try #require(probe.frames("quota.bar").first, "quota bar not laid out (\(where_))")
        let caption = try #require(probe.frames("quota.caption").first, "quota caption not laid out (\(where_))")
        #expect(caption.minY - bar.maxY >= DS.captionGap - 0.5, "caption sits \(caption.minY - bar.maxY)pt under the bar (\(where_))")

        let header = try #require(probe.frames("card.header").first)
        let content = try #require(probe.frames("card.content").first)
        #expect(content.minY - header.maxY >= DS.Space.m - 0.5, "card content starts \(content.minY - header.maxY)pt under the title (\(where_))")

        let label = try #require(probe.frames("row.label").first)
        let control = try #require(probe.frames("row.control").first)
        #expect(label.maxX + DS.Space.m - 0.5 <= control.minX, "row label runs into its control (\(where_))")

        if let title = probe.frames("quota.title").first, let value = probe.frames("quota.value").first {
            #expect(title.maxX < value.minX, "quota title runs into its number (\(where_))")
        }

        for help in probe.frames("help") {
            #expect(help.width <= DS.helpMaxWidth + 0.5, "help line is \(help.width)pt wide (\(where_))")
            #expect(help.height <= 40, "help line wraps past two lines (\(help.height)pt, \(where_))")
        }

        for entry in probe.entries {
            #expect(entry.frame.minX >= -0.5 && entry.frame.maxX <= size.width + 0.5, "\(entry.name) spills out horizontally (\(entry.frame), \(where_))")
        }
    }

    /// A page title and the cards in the page's scroll view start at the same x, away from the window edge.
    @Test(arguments: [440.0, 900.0])
    func pageTitleAndScrolledCardsShareOneEdge(width: Double) throws {
        let probe = LayoutProbe()
        let page = VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("会议录制").font(.title3).padding(.horizontal, DS.Space.page).probe("page.title")
            ScrollView {
                VStack(spacing: DS.Space.s) {
                    ForEach(0..<2) { i in
                        Text("Meeting-\(i).m4a").frame(maxWidth: .infinity, alignment: .leading)
                            .padding(DS.Space.m).cardSurface().probe("page.row")
                    }
                    SettingsCard("卡片") { Text("内容") }.probe("page.card")
                }
            }
            .pageScrollGutter()
            .frame(height: 300)
        }
        .frame(width: width)
        .coordinateSpace(.named(LayoutProbe.space))
        .environment(\.layoutProbe, probe)
        let host = NSHostingView(rootView: page)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()

        let title = try #require(probe.frames("page.title").first)
        let rows = probe.frames("page.row") + probe.frames("page.card")
        #expect(rows.count == 3)
        for r in rows {
            #expect(abs(r.minX - (title.minX + DS.Space.page)) < 0.5, "content at \(r.minX), title text at \(title.minX + DS.Space.page)")
            #expect(width - r.maxX >= DS.Space.page - 0.5)
        }
    }

    @Test func helpCopyLimitsMatchTheLint() {
        #expect(DS.helpMaxCharactersZH == 40)
        for lang in Lang.allCases {
            let c = Self.copy(lang)
            let limit = lang == .zh ? DS.helpMaxCharactersZH : DS.helpMaxCharactersEN
            for line in [c.rowHelp, c.quotaCaption, c.status] {
                #expect(line.count <= limit, "fixture help line too long: \(line)")
            }
        }
    }

    // MARK: Snapshots

    static var snapshotDir: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Snapshots")
    }

    func render(width: CGFloat, scheme: ColorScheme, lang: Lang) -> CGImage? {
        let view = Fixture(copy: Self.copy(lang))
            .frame(width: width)
            .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.96))
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        // The first pass can come back before text and materials are ready; the second one is stable.
        _ = renderer.cgImage
        return renderer.cgImage
    }

    static func rgba(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    @Test(arguments: 0..<cases.count)
    func snapshotMatches(index: Int) throws {
        let (width, scheme, lang) = Self.cases[index]
        let name = "settings-card-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(lang.rawValue).png"
        let url = Self.snapshotDir.appendingPathComponent(name)
        let image = try #require(render(width: width, scheme: scheme, lang: lang))
        let pixels = Self.rgba(image)
        #expect(Set(stride(from: 0, to: pixels.count, by: 4 * 97).map { pixels[$0] }).count > 3, "\(name) rendered blank")
        let record = ProcessInfo.processInfo.environment["UPDATE_SNAPSHOTS"] == "1" || !FileManager.default.fileExists(atPath: url.path)
        if record {
            try FileManager.default.createDirectory(at: Self.snapshotDir, withIntermediateDirectories: true)
            let rep = NSBitmapImageRep(cgImage: image)
            try #require(rep.representation(using: .png, properties: [:])).write(to: url)
            return
        }
        let old = try #require(NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(old.width == image.width && old.height == image.height, "\(name): size changed from \(old.width)×\(old.height) to \(image.width)×\(image.height); re-record with UPDATE_SNAPSHOTS=1 if intended")
        guard old.width == image.width, old.height == image.height else { return }
        let a = Self.rgba(old), b = Self.rgba(image)
        var differing = 0
        for i in stride(from: 0, to: a.count, by: 4) where (0..<3).contains(where: { abs(Int(a[i + $0]) - Int(b[i + $0])) > 24 }) {
            differing += 1
        }
        let share = Double(differing) / Double(image.width * image.height)
        if share >= 0.005 {
            let actual = FileManager.default.temporaryDirectory.appendingPathComponent(name.replacingOccurrences(of: ".png", with: ".actual.png"))
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: actual)
            Issue.record("\(name): \(String(format: "%.2f", share * 100))% of pixels changed (now rendered: \(actual.path)); re-record with UPDATE_SNAPSHOTS=1 if intended")
        }
    }
}
