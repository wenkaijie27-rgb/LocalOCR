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
        syncDockIcon(for: mode)
    }

    public static func syncDockIcon(for mode: AppAppearanceMode) {
        // When Assets.car is bundled, macOS 26 manages all 6 Liquid Glass appearances natively.
        if Bundle.main.url(forResource: "Assets", withExtension: "car") != nil {
            NSApp.applicationIconImage = nil
            return
        }
        let isDark: Bool
        switch mode {
        case .dark:
            isDark = true
        case .light:
            isDark = false
        case .system:
            isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        if let icon = PicktypeBrand.loadDockIcon(dark: isDark) {
            NSApp.applicationIconImage = icon
        }
    }
}
