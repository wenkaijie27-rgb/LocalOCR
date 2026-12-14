import AppKit
import Foundation
import SwiftUI

public enum AppAppearanceMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.stars.fill"
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .system: L10n.t("跟随系统", "System", lang)
        case .light: L10n.t("浅色模式", "Light", lang)
        case .dark: L10n.t("深色模式", "Dark", lang)
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

public enum ButtonHoverStyle: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case appleTVParallax = "apple_tv"
    case glassHighlight = "glass_highlight"
    case none = "none"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .appleTVParallax: "cube.transparent"
        case .glassHighlight: "sparkle"
        case .none: "hand.raised.slash"
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .appleTVParallax: L10n.t("Apple TV 3D 视差", "Apple TV 3D Parallax", lang)
        case .glassHighlight: L10n.t("液态玻璃高亮", "Liquid Glass Highlight", lang)
        case .none: L10n.t("无动效", "None", lang)
        }
    }

    public func localizedDescription(_ lang: AppLanguage) -> String {
        switch self {
        case .appleTVParallax:
            L10n.t("随指针实时产生 3D 倾斜、分层位移与追光高光，移开立即丝滑回正。", "Interactive 3D tilt, depth parallax, and specular sheen with instant reset.", lang)
        case .glassHighlight:
            L10n.t("类似弹窗底部「设置」按钮：无 3D 形变，悬停时点亮柔和高光边框与微底色。", "Calm hover like the popover Settings button: smooth border & subtle glow without 3D tilt.", lang)
        case .none:
            L10n.t("关闭所有按钮悬停光斑与形变动效，最低能耗。", "Disables hover animations and specular effects for minimal energy usage.", lang)
        }
    }
}

public enum SubtitleLLMProofreadMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case off
    case onDemand = "on_demand"
    case always

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .off: L10n.t("关闭", "Off", lang)
        case .onDemand: L10n.t("按需开启", "On-Demand", lang)
        case .always: L10n.t("始终开启", "Always", lang)
        }
    }

    public func localizedDescription(_ lang: AppLanguage) -> String {
        switch self {
        case .off:
            L10n.t("仅使用零延迟本地同音/拼写纠错，不额外消耗 LLM 推理时间。", "Runs only instant local phonetic/spelling correction with zero LLM latency.", lang)
        case .onDemand:
            L10n.t("仅当命中人名/专业术语可疑同音片段时，才抽取前后上下文交由大模型精准确认。", "Invokes LLM only for segments containing ambiguous phonetic matches around custom names/terms.", lang)
        case .always:
            L10n.t("对全部字幕分段交由大模型结合专业术语表做上下文错别字与人名统一精校。", "Proofreads all subtitle segments with full conversational context against your terminology.", lang)
        }
    }
}

public enum SubtitleProofreadProvider: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case localMLX = "local_mlx"
    case customAPI = "custom_api"

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .localMLX: L10n.t("本地 MLX 模型", "Local MLX Model", lang)
        case .customAPI: L10n.t("云端 API (BYOK)", "Cloud API (BYOK)", lang)
        }
    }
}

public struct SubtitleTermQuickPreset: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var terms: String

    public init(id: UUID = UUID(), name: String, terms: String) {
        self.id = id
        self.name = name
        self.terms = terms
    }
}
