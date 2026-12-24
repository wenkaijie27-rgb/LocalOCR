import Foundation

public enum TranslationEngine: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case google
    case microsoft
    case appleOffline
    case localMLX
    case customAPI = "custom_api"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .google: "Google 翻译（默认）"
        case .microsoft: "微软翻译"
        case .appleOffline: "Apple 离线翻译"
        case .localMLX: "本机模型翻译"
        case .customAPI: "在线大模型（自己的 Key）"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .google: L10n.t("Google 翻译（默认）", "Google Translate (default)", lang)
        case .microsoft: L10n.t("微软翻译", "Microsoft Translator", lang)
        case .appleOffline: L10n.t("Apple 离线翻译", "Apple on-device translation", lang)
        case .localMLX: L10n.t("本机模型翻译", "Local model", lang)
        case .customAPI: L10n.t("在线大模型（自己的 Key）", "Online model (your key)", lang)
        }
    }

    public func localizedShortLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .google: "Google"
        case .microsoft: "Microsoft"
        case .appleOffline: L10n.t("Apple 离线", "Apple Offline", lang)
        case .localMLX: L10n.t("本机模型", "Local model", lang)
        case .customAPI: L10n.t("云端 AI", "Cloud AI", lang)
        }
    }

    public func localizedTierDescription(_ lang: AppLanguage) -> String {
        switch self {
        case .google: L10n.t("在线翻译，不占本机内存，适合日常短文本", "Online; uses no local memory. Good for everyday text", lang)
        case .microsoft: L10n.t("在线翻译，失败时改用 Google", "Online; falls back to Google if it fails", lang)
        case .appleOffline: L10n.t("系统自带，完全离线，用 macOS 的语言包", "Built into macOS; fully offline with system language packs", lang)
        case .localMLX: L10n.t("本机模型翻译，遵守词库译法，保留 Markdown 和字幕时间轴", "Local model; follows your lexicon and keeps Markdown and subtitle timing", lang)
        case .customAPI: L10n.t("用你自己的 API Key 接 DeepSeek、OpenAI、Claude、Gemini 或 Ollama", "Your own API key for DeepSeek, OpenAI, Claude, Gemini or Ollama", lang)
        }
    }

    public var shortLabel: String {
        switch self {
        case .google: "Google"
        case .microsoft: "Microsoft"
        case .appleOffline: L10n.now("Apple 离线", "Apple Offline")
        case .localMLX: L10n.now("本机模型", "Local model")
        case .customAPI: L10n.now("云端 AI", "Online AI")
        }
    }

    public var tierDescription: String {
        switch self {
        case .google: "在线翻译，不占本机内存，适合日常短文本"
        case .microsoft: "在线翻译，失败时改用 Google"
        case .appleOffline: "系统自带，完全离线，用 macOS 的语言包"
        case .localMLX: "本机模型翻译，遵守词库译法，保留 Markdown 和字幕时间轴"
        case .customAPI: "用你自己的 API Key 接 DeepSeek、OpenAI、Claude、Gemini 或 Ollama"
        }
    }

    public var backendKey: String {
        switch self {
        case .google: "google"
        case .microsoft: "microsoft"
        case .appleOffline: "google"
        case .localMLX: "mlx"
        case .customAPI: "openai_compat"
        }
    }
}

public enum BYOKProviderPreset: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case deepseek
    case openai
    case gemini
    case openrouter
    case ollama

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deepseek: "DeepSeek"
        case .openai: "OpenAI"
        case .gemini: L10n.now("Google Gemini (OpenAI 兼容)", "Google Gemini (OpenAI compatible)")
        case .openrouter: "OpenRouter"
        case .ollama: L10n.now("本地 Ollama", "Local Ollama")
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .deepseek: "https://api.deepseek.com/v1"
        case .openai: "https://api.openai.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openrouter: "https://openrouter.ai/api/v1"
        case .ollama: "http://127.0.0.1:11434/v1"
        }
    }

    public var defaultModel: String {
        switch self {
        case .deepseek: "deepseek-chat"
        case .openai: "gpt-4o-mini"
        case .gemini: "gemini-2.5-flash"
        case .openrouter: "anthropic/claude-3.5-sonnet"
        case .ollama: "qwen2.5:14b"
        }
    }
}

public enum TranslationPersona: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case general
    case comic
    case academic
    case subtitle
    case technical
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .general: "通用自然"
        case .comic: "漫画汉化组"
        case .academic: "学术论文"
        case .subtitle: "影视字幕"
        case .technical: "软件/技术文档"
        case .custom: "自定义人设"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .general: L10n.t("通用自然", "General Natural", lang)
        case .comic: L10n.t("漫画汉化组", "Manga Scanlation", lang)
        case .academic: L10n.t("学术论文", "Academic Paper", lang)
        case .subtitle: L10n.t("影视字幕", "Video Subtitles", lang)
        case .technical: L10n.t("软件/技术文档", "Technical Docs", lang)
        case .custom: L10n.t("自定义人设", "Custom Prompt", lang)
        }
    }

    public var shortBadge: String {
        switch self {
        case .general: L10n.now("通用", "General")
        case .comic: L10n.now("漫画", "Manga")
        case .academic: L10n.now("论文", "Paper")
        case .subtitle: L10n.now("字幕", "Subtitles")
        case .technical: L10n.now("技术", "Tech")
        case .custom: L10n.now("自定义", "Custom")
        }
    }

    public func systemPrompt(customPrompt: String = "") -> String {
        switch self {
        case .general:
            return "You are a professional translator. Translate accurately and naturally while preserving formatting, punctuation, and line breaks."
        case .comic:
            return "You are a senior manga/comic localization translator. Translate dialogue vividly to match speaker tone, slangs, and conversational rhythm, and localize sound effects (SFX) or cultural idioms naturally instead of literal stiffness."
        case .academic:
            return "You are a bilingual academic researcher. Translate scholarly papers with rigorous, formal terminology, keeping LaTeX math, citations, variables, and structural markers intact."
        case .subtitle:
            return "You are a film and video subtitle translator. Deliver concise, spoken, natural lines that fit on-screen reading pace, keeping pronouns and tone coherent across dialogue context."
        case .technical:
            return "You are a senior software engineer translating technical documentation. Keep code identifiers, CLI flags, API symbols, URLs, and Markdown code blocks untouched."
        case .custom:
            let trimmed = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? TranslationPersona.general.systemPrompt() : trimmed
        }
    }
}

public enum TranslationLanguage: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case zhHans = "zh-Hans"
    case en = "en"
    case ja = "ja"
    case ko = "ko"
    case zhHant = "zh-Hant"
    case fr = "fr"
    case de = "de"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .zhHans: "简体中文"
        case .en: "English"
        case .ja: "日本語"
        case .ko: "한국어"
        case .zhHant: "繁體中文"
        case .fr: "Français"
        case .de: "Deutsch"
        }
    }

    public var shortBadge: String {
        switch self {
        case .zhHans: L10n.now("中(简)", "ZH-S")
        case .en: "EN"
        case .ja: L10n.now("日", "JA")
        case .ko: L10n.now("韩", "KO")
        case .zhHant: L10n.now("中(繁)", "ZH-T")
        case .fr: "FR"
        case .de: "DE"
        }
    }

    public var googleCode: String {
        switch self {
        case .zhHans: "zh-CN"
        case .zhHant: "zh-TW"
        case .en: "en"
        case .ja: "ja"
        case .ko: "ko"
        case .fr: "fr"
        case .de: "de"
        }
    }

    public var microsoftCode: String {
        switch self {
        case .zhHans: "zh-Hans"
        case .zhHant: "zh-Hant"
        case .en: "en"
        case .ja: "ja"
        case .ko: "ko"
        case .fr: "fr"
        case .de: "de"
        }
    }

    public var appleIdentifier: String {
        switch self {
        case .zhHans: "zh-Hans"
        case .zhHant: "zh-Hant"
        case .en: "en"
        case .ja: "ja"
        case .ko: "ko"
        case .fr: "fr"
        case .de: "de"
        }
    }
}

public enum SubtitleTranslateMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case none = "none"
    case translatedOnly = "translated_only"
    case bilingual = "bilingual"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: "无翻译"
        case .translatedOnly: "转换为译文"
        case .bilingual: "双语 (原上译下)"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .none: L10n.t("无翻译", "Original Only", lang)
        case .translatedOnly: L10n.t("转换为译文", "Translated Only", lang)
        case .bilingual: L10n.t("双语 (原上译下)", "Bilingual (Orig/Trans)", lang)
        }
    }
}

public struct TranslationRequestOptions: Sendable, Equatable {
    public var persona: TranslationPersona
    public var customPersonaPrompt: String
    public var glossary: String?
    public var mlxModel: String?
    public var apiBaseURL: String
    public var apiKey: String
    public var apiModel: String
    public var usePersistentCache: Bool
    public var fallbackToOnlineOnAppleUnavailable: Bool

    public static let `default` = TranslationRequestOptions()

    public init(
        persona: TranslationPersona = .general,
        customPersonaPrompt: String = "",
        glossary: String? = nil,
        mlxModel: String? = nil,
        apiBaseURL: String = BYOKProviderPreset.deepseek.defaultBaseURL,
        apiKey: String = "",
        apiModel: String = BYOKProviderPreset.deepseek.defaultModel,
        usePersistentCache: Bool = true,
        fallbackToOnlineOnAppleUnavailable: Bool = false
    ) {
        self.persona = persona
        self.customPersonaPrompt = customPersonaPrompt
        self.glossary = glossary
        self.mlxModel = mlxModel
        self.apiBaseURL = apiBaseURL
        self.apiKey = apiKey
        self.apiModel = apiModel
        self.usePersistentCache = usePersistentCache
        self.fallbackToOnlineOnAppleUnavailable = fallbackToOnlineOnAppleUnavailable
    }
}

public struct TranslationResult: Equatable, Sendable {
    public let translatedText: String
    public let engineLabel: String
    public let targetLang: TranslationLanguage
    public let elapsedMs: Int

    public init(
        translatedText: String,
        engineLabel: String,
        targetLang: TranslationLanguage,
        elapsedMs: Int
    ) {
        self.translatedText = translatedText
        self.engineLabel = engineLabel
        self.targetLang = targetLang
        self.elapsedMs = elapsedMs
    }
}

public enum ComicSFXStrategy: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case sideNote = "side_note"
    case skip = "skip"
    case replace = "replace"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sideNote: "旁侧小字白描边注释（推荐）"
        case .skip: "仅译对白与旁白（跳过拟声词）"
        case .replace: "全量无损修补并重嵌"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .sideNote: L10n.t("旁侧小字白描边注释（推荐）", "Side Halo Notes (Recommended)", lang)
        case .skip: L10n.t("仅译对白与旁白（跳过拟声词）", "Dialogue & Narration Only (Skip SFX)", lang)
        case .replace: L10n.t("全量无损修补并重嵌", "Inpaint & Replace All", lang)
        }
    }

    public var shortLabel: String {
        switch self {
        case .sideNote: L10n.now("旁侧白描边", "side notes")
        case .skip: L10n.now("跳过拟声词", "skip SFX")
        case .replace: L10n.now("擦除重嵌", "replace")
        }
    }
}
