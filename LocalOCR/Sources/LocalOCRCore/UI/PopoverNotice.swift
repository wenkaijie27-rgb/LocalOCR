import SwiftUI

/// A line at the top of the menu bar popover for something the user should know now:
/// a new version, a failed job, the LAN service being open. A click goes to the place that deals with it.
public struct PopoverNotice: Identifiable {
    public enum Tone: Sendable { case info, warning }

    public let id: String
    public let symbol: String
    public let text: String
    public let tone: Tone
    public let open: @MainActor () -> Void

    public init(id: String, symbol: String, text: String, tone: Tone = .info, open: @escaping @MainActor () -> Void) {
        self.id = id
        self.symbol = symbol
        self.text = text
        self.tone = tone
        self.open = open
    }

    /// 「有新版本」, the same in both editions; nil when there is nothing new.
    @MainActor
    public static func update(_ state: AppUpdateState, lang: AppLanguage, open: @escaping @MainActor () -> Void) -> PopoverNotice? {
        state.hint(lang).map { PopoverNotice(id: "update", symbol: "arrow.down.circle.fill", text: $0, open: open) }
    }
}

public struct PopoverNoticeList: View {
    private let notices: [PopoverNotice]

    public init(_ notices: [PopoverNotice]) {
        self.notices = notices
    }

    public var body: some View {
        if !notices.isEmpty {
            VStack(spacing: DS.Space.xs) {
                ForEach(notices) { notice in
                    Button(action: notice.open) {
                        HStack(spacing: DS.Space.s) {
                            Image(systemName: notice.symbol)
                                .foregroundStyle(notice.tone == .warning ? Color.orange : Color.accentColor)
                                .accessibilityHidden(true)
                            Text(notice.text)
                                .font(.caption)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: DS.Space.s)
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, DS.Space.m)
                        .padding(.vertical, DS.Space.s)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
