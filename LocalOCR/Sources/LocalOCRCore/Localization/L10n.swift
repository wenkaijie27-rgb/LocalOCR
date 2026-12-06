import Foundation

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
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "zh"
            return !preferred.hasPrefix("zh")
        }
    }

    public static func t(_ zh: String, _ en: String, _ lang: AppLanguage) -> String {
        isEnglish(lang) ? en : zh
    }
}
