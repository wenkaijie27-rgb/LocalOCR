import Foundation
import os

public enum AppLanguage: String, CaseIterable, Sendable, Codable, Identifiable {
    case system
    case zhHans = "zh-Hans"
    case en

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: "跟随系统 / System"
        case .zhHans: "简体中文"
        case .en: "English"
        }
    }
}

public enum L10n {
    public static func isEnglish(_ lang: AppLanguage) -> Bool {
        switch lang {
        case .en:
            return true
        case .zhHans:
            return false
        case .system:
            // Read through UserDefaults: unlike Locale, it notices when `followInterfaceLanguage` changes the value.
            let preferred = (UserDefaults.standard.stringArray(forKey: systemKey) ?? Locale.preferredLanguages).first?.lowercased() ?? "zh"
            return !preferred.hasPrefix("zh")
        }
    }

    public static func t(_ zh: String, _ en: String, _ lang: AppLanguage) -> String {
        isEnglish(lang) ? en : zh
    }

    /// The app's interface language, for code that has no settings at hand: errors and progress texts made
    /// on background tasks. `AppSettings` keeps it up to date.
    private static let current = OSAllocatedUnfairLock(initialState: AppLanguage.zhHans)

    public static func setCurrent(_ lang: AppLanguage) {
        current.withLock { $0 = lang }
    }

    public static var currentLanguage: AppLanguage { current.withLock { $0 } }

    private static let systemKey = "AppleLanguages"

    /// Makes the parts macOS draws (buttons in file panels, permission requests) use the interface language
    /// from the next launch. "System" leaves the choice made in System Settings alone.
    public static func followInterfaceLanguage(_ lang: AppLanguage, defaults: UserDefaults, domain: String) {
        let own = defaults.persistentDomain(forName: domain)?[systemKey] as? [String]
        switch lang {
        case .en: defaults.set(["en"], forKey: systemKey)
        case .zhHans: defaults.set(["zh-Hans"], forKey: systemKey)
        case .system:
            if own == ["en"] || own == ["zh-Hans"] { defaults.removeObject(forKey: systemKey) }
        }
    }

    public static func now(_ zh: String, _ en: String) -> String {
        t(zh, en, currentLanguage)
    }
}
