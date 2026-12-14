import AppKit
import Foundation

@MainActor
public enum AppearanceManager {
    public static func apply(_ mode: AppAppearanceMode) {
        let appearance = mode.nsAppearance
        NSApp.appearance = appearance
        for window in NSApp.windows {
            window.appearance = appearance
        }
    }
}
