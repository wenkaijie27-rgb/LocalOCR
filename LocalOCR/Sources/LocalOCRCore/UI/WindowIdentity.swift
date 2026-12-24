import AppKit

/// Finds a SwiftUI window by the id of its scene. Titles change with the language, so they are never used for this.
public enum WindowIdentity {
    /// SwiftUI names the window of `Window(id: "batch")` "batch" or "batch-AppWindow-1".
    public nonisolated static func matches(_ identifier: String?, sceneID: String) -> Bool {
        guard let identifier else { return false }
        return identifier == sceneID || identifier.hasPrefix(sceneID + "-")
    }

    @MainActor
    public static func window(_ sceneID: String) -> NSWindow? {
        NSApp.windows.first { matches($0.identifier?.rawValue, sceneID: sceneID) }
    }
}
