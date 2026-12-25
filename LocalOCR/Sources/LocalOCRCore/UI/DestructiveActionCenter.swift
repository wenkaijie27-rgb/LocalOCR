import Observation
import SwiftUI

/// One place for "are you sure?" dialogs and the "已删除 · 撤销" toast that follows a deletion.
///
/// Rule for the whole app: anything that removes user data asks first (`confirm`) when it removes a
/// whole file, table or recording, and every removal offers an undo (`offerUndo`) for a few seconds.
/// Files go to the macOS Trash, never straight off the disk.
@MainActor
@Observable
public final class DestructiveActionCenter {
    public struct Confirmation: Identifiable {
        public let id = UUID()
        public let title: String
        public let message: String
        public let confirmTitle: String
        public let action: @MainActor () -> Void
    }

    public var pending: Confirmation?
    public private(set) var toast: UndoableDeletion?
    public private(set) var toastNote: String?
    public var isToastHovered = false

    public init() {}

    public func confirm(title: String, message: String, confirmTitle: String, action: @escaping @MainActor () -> Void) {
        pending = Confirmation(title: title, message: message, confirmTitle: confirmTitle, action: action)
    }

    /// Shows the undo toast for ~8 s of unhovered time, pausing while the pointer hovers over it.
    public func offerUndo(_ deletion: UndoableDeletion?) {
        guard let deletion else { return }
        toast = deletion
        toastNote = nil
        isToastHovered = false
        let id = deletion.id
        Task { [weak self] in
            var elapsed: Double = 0
            var graceAfterUnhover: Double = 0
            let step: Double = 0.25
            while elapsed < 8.0 || graceAfterUnhover > 0 {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.toast?.id == id else { return }
                if self.isToastHovered {
                    graceAfterUnhover = 1.5
                } else if elapsed < 8.0 {
                    elapsed += step
                    graceAfterUnhover = max(0, graceAfterUnhover - step)
                } else {
                    graceAfterUnhover = max(0, graceAfterUnhover - step)
                }
            }
            guard let self, self.toast?.id == id else { return }
            self.toast = nil
            self.isToastHovered = false
        }
    }

    /// Shows the same undo toast for non-deletion actions such as resetting settings to defaults.
    public func offerActionUndo(message: String, undo: @escaping @MainActor @Sendable () -> Bool) {
        let wrapped = UndoableDeletion(message: message, undo: undo)
        offerUndo(wrapped)
    }

    /// Shows a short note in the same place (no undo button).
    public func note(_ text: String) {
        toast = nil
        toastNote = text
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, self.toastNote == text else { return }
            self.toastNote = nil
        }
    }

    public func undo(lang: AppLanguage) {
        guard let toast else { return }
        self.toast = nil
        if toast.undo() {
            note(L10n.t("已撤销", "Undone", lang))
        } else {
            note(L10n.t("没能撤销：文件可能已从废纸篓清掉", "Could not undo: the file may have left the Trash", lang))
        }
    }

    public func dismissToast() {
        toast = nil
        toastNote = nil
    }
}

private struct DestructiveActionHost: ViewModifier {
    let center: DestructiveActionCenter
    let lang: AppLanguage

    func body(content: Content) -> some View {
        content
            .alert(
                center.pending?.title ?? "",
                isPresented: Binding(
                    get: { center.pending != nil },
                    set: { if !$0 { center.pending = nil } }
                ),
                presenting: center.pending
            ) { item in
                Button(L10n.t("取消", "Cancel", lang), role: .cancel) { center.pending = nil }
                Button(item.confirmTitle, role: .destructive) {
                    center.pending = nil
                    item.action()
                }
            } message: { item in
                Text(item.message)
            }
            .overlay(alignment: .bottom) {
                if center.toast != nil || center.toastNote != nil {
                    HStack(spacing: 12) {
                        Image(systemName: center.toast != nil ? "trash" : "checkmark.circle")
                            .foregroundStyle(.secondary)
                        Text(center.toast?.message ?? center.toastNote ?? "")
                            .font(.callout)
                            .lineLimit(2)
                        if center.toast != nil {
                            Button(L10n.t("撤销", "Undo", lang)) { center.undo(lang: lang) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                        Button {
                            center.dismissToast()
                        } label: {
                            Image(systemName: "xmark").font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: Capsule())
                    .onHover { center.isToastHovered = $0 }
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.18), value: center.toast?.id)
            .animation(.easeOut(duration: 0.18), value: center.toastNote)
    }
}

public extension View {
    /// Hosts the confirmation dialog and undo toast of `center` over this view.
    func destructiveActionHost(_ center: DestructiveActionCenter, lang: AppLanguage) -> some View {
        modifier(DestructiveActionHost(center: center, lang: lang))
    }
}
