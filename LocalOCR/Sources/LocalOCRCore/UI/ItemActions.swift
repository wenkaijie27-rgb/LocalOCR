import AppKit
import SwiftUI

/// The right-click menu and drag-out every file row in the app shares, so rows behave the same everywhere:
/// open, show in Finder, copy the path, remove; dragging a row drags its result (or its source) to Finder or another app.
public extension View {
    func fileItemActions(source: URL, outputs: [URL] = [], lang: AppLanguage, onRemove: (() -> Void)? = nil) -> some View {
        modifier(FileItemActions(source: source, outputs: outputs, lang: lang, onRemove: onRemove))
    }

    /// Right-click menu for a block of text (a result, a history entry): copy, and drag it out as text.
    func textItemActions(_ text: String, secondary: (title: String, text: String)? = nil, lang: AppLanguage) -> some View {
        contextMenu {
            Button(L10n.t("复制", "Copy", lang)) { ItemActionsPasteboard.copy(text) }
                .disabled(text.isEmpty)
            if let secondary, !secondary.text.isEmpty {
                Button(secondary.title) { ItemActionsPasteboard.copy(secondary.text) }
            }
        }
        .draggable(text)
    }
}

public enum ItemActionsPasteboard {
    @MainActor public static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct FileItemActions: ViewModifier {
    let source: URL
    let outputs: [URL]
    let lang: AppLanguage
    let onRemove: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if let first = outputs.first {
                    Button(L10n.t("打开结果", "Open result", lang)) { NSWorkspace.shared.open(first) }
                    Button(L10n.t("在 Finder 中显示结果", "Show result in Finder", lang)) {
                        NSWorkspace.shared.activateFileViewerSelecting(outputs)
                    }
                    Divider()
                }
                Button(L10n.t("打开原文件", "Open original", lang)) { NSWorkspace.shared.open(source) }
                Button(L10n.t("在 Finder 中显示原文件", "Show original in Finder", lang)) {
                    NSWorkspace.shared.activateFileViewerSelecting([source])
                }
                Button(L10n.t("复制路径", "Copy path", lang)) {
                    ItemActionsPasteboard.copy((outputs.first ?? source).path)
                }
                if let onRemove {
                    Divider()
                    Button(L10n.t("移出列表", "Remove from list", lang), role: .destructive, action: onRemove)
                }
            }
            .draggable(outputs.first ?? source)
    }
}
