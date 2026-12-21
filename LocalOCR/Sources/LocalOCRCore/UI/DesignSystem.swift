import AppKit
import SwiftUI

/// The layout rules of the whole app in one place (see `.agents/rules/macos-swiftui-hig.md` §5).
/// Pages place these components; they do not pick their own spacing, radii or font sizes.
/// `LocalOCR/scripts/ui_lint.py` fails the build when a view goes around them.
public enum DS {
    /// Spacing scale. Nothing else is used between or inside views.
    public enum Space {
        /// Text and the control it belongs to.
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        /// Rows of a card.
        public static let m: CGFloat = 12
        /// Groups inside a card, cards on a page, card padding.
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 24
        /// Left and right edge of every page (titles, cards and scrolling content share it).
        public static let page: CGFloat = 24
    }

    /// Flat card surface: the main window's look. Glass is kept for things that float (HUD, popover, toasts).
    public enum Surface {
        public static let fill: Double = 0.05
        public static let stroke: Double = 0.08
    }

    /// Corner radii: tags and small buttons, panels inside a card, cards.
    public enum Radius {
        public static let small: CGFloat = 6
        public static let medium: CGFloat = 10
        public static let large: CGFloat = 14
    }

    /// Longest line of explanatory text on screen; longer lines are hard to read.
    public static let helpMaxWidth: CGFloat = 560
    /// Gap between a bar or control and the caption under it.
    public static let captionGap: CGFloat = 6
    /// A one-line help text holds at most this many characters (Chinese / English); longer goes into an ⓘ.
    public static let helpMaxCharactersZH = 40
    public static let helpMaxCharactersEN = 90
}

// MARK: - Layout probe

/// Records where the parts of the shared components end up, so tests can check gaps, overlaps and overflow
/// at several widths, both color schemes and both languages. Pages never set it; it costs nothing when absent.
@MainActor
public final class LayoutProbe {
    public struct Entry: Sendable { public let name: String; public let frame: CGRect }
    public private(set) var entries: [Entry] = []
    public static let space = "layout-probe-root"
    public init() {}
    func record(_ name: String, _ frame: CGRect) {
        entries.removeAll { $0.name == name && $0.frame.origin == frame.origin }
        entries.append(Entry(name: name, frame: frame))
    }
    public func frames(_ name: String) -> [CGRect] { entries.filter { $0.name == name }.map(\.frame) }
}

private struct LayoutProbeKey: EnvironmentKey {
    static let defaultValue: LayoutProbe? = nil
}

public extension EnvironmentValues {
    var layoutProbe: LayoutProbe? {
        get { self[LayoutProbeKey.self] }
        set { self[LayoutProbeKey.self] = newValue }
    }
}

struct ProbeModifier: ViewModifier {
    let name: String
    @Environment(\.layoutProbe) private var probe

    func body(content: Content) -> some View {
        if let probe {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(LayoutProbe.space)) } action: { probe.record(name, $0) }
        } else {
            content
        }
    }
}

extension View {
    func probe(_ name: String) -> some View { modifier(ProbeModifier(name: name)) }
}

// MARK: - ⓘ

/// Which ⓘ is open. One at a time, app-wide: hovering opens it after a short delay, clicking keeps it open.
@MainActor
@Observable
public final class InfoPopoverCenter {
    public static let shared = InfoPopoverCenter()
    public var openID: String?
    public var pinned = false
    private var pending: Task<Void, Never>?

    public func hover(_ id: String, inside: Bool) {
        pending?.cancel()
        if inside {
            guard openID != id else { return }
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self else { return }
                if !self.pinned || self.openID == nil { self.openID = id; self.pinned = false }
            }
        } else if openID == id, !pinned {
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self, !self.pinned, self.openID == id else { return }
                self.openID = nil
            }
        }
    }

    public func toggle(_ id: String) {
        pending?.cancel()
        if openID == id, pinned {
            openID = nil
            pinned = false
        } else {
            openID = id
            pinned = true
        }
    }

    public func close(_ id: String) {
        if openID == id { openID = nil; pinned = false }
    }
}

/// ⓘ next to a title: the longer explanation, shown on hover or click instead of on the page.
public struct InfoButton: View {
    let text: String
    let id: String
    private let center = InfoPopoverCenter.shared

    public init(_ text: String, id: String? = nil) {
        self.text = text
        self.id = id ?? String(text.hashValue)
    }

    public var body: some View {
        Button {
            center.toggle(id)
        } label: {
            Image(systemName: "info.circle")
                .imageScale(.small)
                .foregroundStyle(center.openID == id ? Color.accentColor : Color.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { center.hover(id, inside: $0) }
        .popover(isPresented: Binding(get: { center.openID == id }, set: { if !$0 { center.close(id) } }), arrowEdge: .bottom) {
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(DS.Space.m)
        }
        .accessibilityLabel(Text(verbatim: "ⓘ"))
        .accessibilityHint(Text(text))
    }
}

// MARK: - Text

/// One line of help under a title. Longer explanations belong in an `InfoButton`.
public struct HelpText: View {
    let text: String
    public init(_ text: String) { self.text = text }

    public var body: some View {
        CappedWidth(maxWidth: DS.helpMaxWidth) {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .probe("help")
    }
}

/// Lays its content out no wider than `maxWidth`, but only as wide as the content needs,
/// so an ⓘ placed after a short help line sits right next to it.
public struct CappedWidth: Layout {
    let maxWidth: CGFloat
    public init(maxWidth: CGFloat) { self.maxWidth = maxWidth }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let width = min(proposal.width ?? maxWidth, maxWidth)
        return child.sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/// A short status or warning line with an icon (errors, over budget, needs download).
public struct StatusLine: View {
    public enum Kind { case info, success, warning, error }
    let text: String
    let kind: Kind
    public init(_ text: String, kind: Kind = .info) {
        self.text = text
        self.kind = kind
    }

    public var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .font(.caption)
        .foregroundStyle(kind == .info ? Color.secondary : Color.primary)
    }

    private var symbol: String {
        switch kind {
        case .info: "info.circle"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch kind {
        case .info: .secondary
        case .success: .green
        case .warning: .orange
        case .error: .red
        }
    }
}

// MARK: - Containers

/// A settings card: a title that reads above its rows, an optional ⓘ and trailing control, even padding.
public struct SettingsCard<Content: View, Accessory: View>: View {
    let title: String
    let info: String?
    let accessory: Accessory
    let content: Content

    public init(_ title: String, info: String? = nil, @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title
        self.info = info
        self.accessory = accessory()
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: DS.Space.xs) {
                Text(title).font(.headline).probe("card.title")
                if let info { InfoButton(info) }
                Spacer(minLength: DS.Space.s)
                accessory
            }
            .probe("card.header")
            content.probe("card.content")
        }
        .padding(DS.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

public extension View {
    /// A card on a page: flat fill and a hairline edge, same in Settings and the main window.
    func cardSurface(cornerRadius: CGFloat = DS.Radius.large) -> some View {
        background(Color.primary.opacity(DS.Surface.fill), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(DS.Surface.stroke), lineWidth: 1)
            }
    }

    /// Margins of a page's main scroll view, so scrolled content lines up with the page title.
    func pageScrollGutter(bottom: CGFloat = DS.Space.l) -> some View {
        macOSScrollGutter(leading: DS.Space.page, trailing: DS.Space.page, top: 2, bottom: bottom, indicatorTrailing: 4, indicatorVertical: 6)
    }
}

public extension SettingsCard where Accessory == EmptyView {
    init(_ title: String, info: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, info: info, accessory: { EmptyView() }, content: content)
    }
}

/// One setting: name (and an optional one-line help and ⓘ) on the left, its control on the right.
public struct SettingsRow<Control: View>: View {
    let title: String
    let help: String?
    let info: String?
    let control: Control

    public init(_ title: String, help: String? = nil, info: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.help = help
        self.info = info
        self.control = control()
    }

    public var body: some View {
        HStack(alignment: help == nil ? .center : .firstTextBaseline, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.xs) {
                    Text(title)
                    if let info { InfoButton(info) }
                }
                if let help { HelpText(help) }
            }
            .probe("row.label")
            Spacer(minLength: DS.Space.m)
            control.probe("row.control")
        }
    }
}

public extension View {
    /// Outlines a card for a moment after ⌘F jumped to it.
    func searchHighlight(_ on: Bool) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .opacity(on ? 1 : 0)
                .animation(.easeOut(duration: 0.3), value: on)
                .allowsHitTesting(false)
        }
    }
}

/// A divider between groups of rows inside a card.
public struct GroupDivider: View {
    public init() {}
    public var body: some View {
        Divider().padding(.vertical, DS.Space.xs)
    }
}

/// A sub-panel inside a card (a list item, a status block).
public extension View {
    func insetPanel() -> some View {
        padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous))
    }
}

// MARK: - Small parts

/// A small rounded label (a badge, a count, a state).
public struct TagLabel: View {
    let text: String
    let color: Color
    public init(_ text: String, color: Color = .secondary) {
        self.text = text
        self.color = color
    }

    public var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, DS.Space.s)
            .padding(.vertical, 2)
            .foregroundStyle(color == .secondary ? Color.secondary : color)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
    }
}

/// A usage bar: fill, an optional marker line, the number on the right, and a caption under it with room to breathe.
public struct QuotaBar: View {
    let title: String?
    let fraction: Double
    let marker: Double?
    let valueText: String
    let caption: String?
    let color: Color

    public init(title: String? = nil, fraction: Double, marker: Double? = nil, valueText: String, caption: String? = nil, color: Color = .accentColor) {
        self.title = title
        self.fraction = fraction
        self.marker = marker
        self.valueText = valueText
        self.caption = caption
        self.color = color
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DS.captionGap) {
            HStack(alignment: .firstTextBaseline) {
                if let title { Text(title).font(.callout).probe("quota.title") }
                Spacer(minLength: DS.Space.s)
                Text(valueText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .probe("quota.value")
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(color).frame(width: max(4, geo.size.width * min(1, max(0, fraction))))
                    if let marker {
                        Rectangle()
                            .fill(Color.primary.opacity(0.55))
                            .frame(width: 1.5, height: 12)
                            .offset(x: geo.size.width * min(1, max(0, marker)))
                    }
                }
            }
            .frame(height: 8)
            .probe("quota.bar")
            if let caption { HelpText(caption).probe("quota.caption") }
        }
    }
}
