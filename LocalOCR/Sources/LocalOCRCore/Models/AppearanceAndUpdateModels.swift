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
            L10n.t("按钮随指针轻微倾斜并带高光，移开后复原。", "Buttons tilt slightly with a highlight under the pointer and reset when it leaves.", lang)
        case .glassHighlight:
            L10n.t("悬停时只亮起边框和浅底色，不倾斜。", "On hover, only a border and light fill appear; no tilt.", lang)
        case .none:
            L10n.t("悬停时没有动画。", "No hover animation.", lang)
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
        case .onDemand: L10n.t("只查可疑处", "Doubtful parts", lang)
        case .always: L10n.t("全部校对", "Everything", lang)
        }
    }

    public func localizedDescription(_ lang: AppLanguage) -> String {
        switch self {
        case .off:
            L10n.t("只用本机的读音和拼写纠错，不用大模型，不增加耗时。", "Only local sound and spelling correction; no language model, no extra time.", lang)
        case .onDemand:
            L10n.t("只有疑似听错了人名或术语的句子，才连同前后文交给大模型确认。", "Only lines that may have misheard a name or term go to a language model, with their context.", lang)
        case .always:
            L10n.t("每一段字幕都交给大模型，按上下文和词库统一错字和人名。", "Every subtitle line goes to a language model, which fixes typos and names against context and your lexicon.", lang)
        }
    }
}

public enum SubtitleProofreadProvider: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case localMLX = "local_mlx"
    case customAPI = "custom_api"

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .localMLX: L10n.t("本机模型", "Local model", lang)
        case .customAPI: L10n.t("在线服务（自己的 Key）", "Online service (your key)", lang)
        }
    }
}

