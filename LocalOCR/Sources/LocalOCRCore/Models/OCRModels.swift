import AppKit
import Carbon
import Foundation

public enum OutputFormat: String, CaseIterable, Sendable, Codable, Identifiable {
    case plainText
    case markdown

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .plainText: "纯文本"
        case .markdown: "Markdown"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .plainText: L10n.t("纯文本", "Plain Text", lang)
        case .markdown: "Markdown"
        }
    }
}

public enum RoutingMode: String, CaseIterable, Sendable, Codable, Identifiable {
    case auto
    case visionOnly
    case alwaysMLX

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: "自动选择（推荐）"
        case .visionOnly: "只用系统识别（最快）"
        case .alwaysMLX: "总是用本机模型精识别"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .auto: L10n.t("自动选择（推荐）", "Automatic (recommended)", lang)
        case .visionOnly: L10n.t("只用系统识别（最快）", "System recognition only (fastest)", lang)
        case .alwaysMLX: L10n.t("总是用本机模型精识别", "Always use the local model", lang)
        }
    }
}

public enum MLXServerStatus: Equatable, Sendable {
    case stopped
    case starting
    case warm
    case unloading
    case error(String)

    public var displayText: String {
        switch self {
        case .stopped: "未加载"
        case .starting: "加载中…"
        case .warm: "已加载"
        case .unloading: "释放中…"
        case .error(let msg): "异常: \(msg)"
        }
    }

    public func localizedDisplayText(_ lang: AppLanguage) -> String {
        switch self {
        case .stopped: L10n.t("未加载", "Not loaded", lang)
        case .starting: L10n.t("加载中…", "Loading…", lang)
        case .warm: L10n.t("已加载", "Loaded", lang)
        case .unloading: L10n.t("释放中…", "Unloading…", lang)
        case .error(let msg): L10n.t("异常: \(msg)", "Error: \(msg)", lang)
        }
    }

    public var isWarm: Bool {
        if case .warm = self { return true }
        return false
    }
}

public enum OCRStatus: Equatable, Sendable {
    case idle
    case capturing
    case analyzingVision
    case visionCopiedRefiningMLX(preview: String, reasons: [String])
    case completedVision(elapsedMs: Int, charCount: Int, preview: String)
    case completedMLX(elapsedSec: Double, charCount: Int, isMarkdown: Bool, clipboardOverwritten: Bool, preview: String)
    case fallbackVision(reason: String, preview: String)
    case emptyCapture
    case error(String)
}

public struct OCRHistoryItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let sourceImagePath: String
    public let isPDFSource: Bool
    public var visionText: String
    public var mlxMarkdown: String?
    public var mlxPlainText: String?
    public var activeFormat: OutputFormat
    public var engineLabel: String
    public var routingReasons: [String]
    public var elapsedMs: Int
    public var isRefiningMLX: Bool
    public var hasComplexLayout: Bool
    public var isVerticalJapanese: Bool
    public var translatedText: String?
    public var translationEngineLabel: String?
    public var translationTargetLang: String?
    public var isTranslating: Bool
    /// Why the last translation failed. Kept apart from `translatedText` so it can never be copied as a translation.
    public var translationError: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        sourceImagePath: String,
        isPDFSource: Bool = false,
        visionText: String,
        mlxMarkdown: String? = nil,
        mlxPlainText: String? = nil,
        activeFormat: OutputFormat = .plainText,
        engineLabel: String,
        routingReasons: [String],
        elapsedMs: Int,
        isRefiningMLX: Bool = false,
        hasComplexLayout: Bool = false,
        isVerticalJapanese: Bool = false,
        translatedText: String? = nil,
        translationEngineLabel: String? = nil,
        translationTargetLang: String? = nil,
        isTranslating: Bool = false,
        translationError: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.sourceImagePath = sourceImagePath
        self.isPDFSource = isPDFSource
        self.visionText = visionText
        self.mlxMarkdown = mlxMarkdown
        self.mlxPlainText = mlxPlainText
        self.activeFormat = activeFormat
        self.engineLabel = engineLabel
        self.routingReasons = routingReasons
        self.elapsedMs = elapsedMs
        self.isRefiningMLX = isRefiningMLX
        self.hasComplexLayout = hasComplexLayout
        self.isVerticalJapanese = isVerticalJapanese
        self.translatedText = translatedText
        self.translationEngineLabel = translationEngineLabel
        self.translationTargetLang = translationTargetLang
        self.isTranslating = isTranslating
        self.translationError = translationError
    }

    public var currentText: String {
        switch activeFormat {
        case .markdown:
            return mlxMarkdown ?? mlxPlainText ?? visionText
        case .plainText:
            return mlxPlainText ?? visionText
        }
    }

    public var previewLine: String {
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "（无文本）" }
        return trimmed.replacingOccurrences(of: "\n", with: " ")
    }
}

public enum HotKeyPreset: String, CaseIterable, Sendable, Codable, Identifiable {
    case cmdShift2
    case optShiftS
    case ctrlShiftO
    case cmdShiftX

    public var id: String { rawValue }

    public var displayLabel: String {
        HotKeyBinding.from(preset: self).displayLabel
    }
}

public struct HotKeyBinding: Codable, Equatable, Hashable, Sendable {
    public let keyCode: UInt32
    public let carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    public static let defaultColorPicker = HotKeyBinding(
        keyCode: UInt32(kVK_ANSI_C),
        carbonModifiers: UInt32(optionKey | shiftKey)
    )

    public static let defaultScrollCapture = HotKeyBinding(
        keyCode: UInt32(kVK_ANSI_L),
        carbonModifiers: UInt32(optionKey | shiftKey)
    )

    public static let defaultMeetingRecording = HotKeyBinding(
        keyCode: UInt32(kVK_ANSI_R),
        carbonModifiers: UInt32(optionKey | shiftKey)
    )

    public static func from(preset: HotKeyPreset) -> HotKeyBinding {
        switch preset {
        case .cmdShift2:
            return HotKeyBinding(keyCode: UInt32(kVK_ANSI_2), carbonModifiers: UInt32(cmdKey | shiftKey))
        case .optShiftS:
            return HotKeyBinding(keyCode: UInt32(kVK_ANSI_S), carbonModifiers: UInt32(optionKey | shiftKey))
        case .ctrlShiftO:
            return HotKeyBinding(keyCode: UInt32(kVK_ANSI_O), carbonModifiers: UInt32(controlKey | shiftKey))
        case .cmdShiftX:
            return HotKeyBinding(keyCode: UInt32(kVK_ANSI_X), carbonModifiers: UInt32(cmdKey | shiftKey))
        }
    }

    public static func from(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) -> HotKeyBinding? {
        // Ignore pure modifier keys
        let modifierOnlyKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        if modifierOnlyKeyCodes.contains(keyCode) {
            return nil
        }

        // Ignore bare navigation / confirm keys
        let disallowedBareKeys: Set<UInt16> = [
            UInt16(kVK_Escape), UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter),
            UInt16(kVK_Tab), UInt16(kVK_Delete), UInt16(kVK_ForwardDelete),
        ]
        var mods: UInt32 = 0
        if modifierFlags.contains(.control) { mods |= UInt32(controlKey) }
        if modifierFlags.contains(.option) { mods |= UInt32(optionKey) }
        if modifierFlags.contains(.shift) { mods |= UInt32(shiftKey) }
        if modifierFlags.contains(.command) { mods |= UInt32(cmdKey) }

        if disallowedBareKeys.contains(keyCode) && mods == 0 {
            return nil
        }

        let hasPrimaryMod = modifierFlags.contains(.command)
            || modifierFlags.contains(.option)
            || modifierFlags.contains(.control)
        let isFKey = isFunctionKey(keyCode: UInt32(keyCode))

        guard hasPrimaryMod || isFKey else {
            return nil
        }

        return HotKeyBinding(keyCode: UInt32(keyCode), carbonModifiers: mods)
    }

    public var displayLabel: String {
        var result = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { result += "⌃" }
        if (carbonModifiers & UInt32(optionKey)) != 0 { result += "⌥" }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { result += "⇧" }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { result += "⌘" }
        result += Self.keyDisplayString(for: keyCode)
        return result
    }

    private static func isFunctionKey(keyCode: UInt32) -> Bool {
        let fKeys: Set<UInt32> = [
            UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4),
            UInt32(kVK_F5), UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8),
            UInt32(kVK_F9), UInt32(kVK_F10), UInt32(kVK_F11), UInt32(kVK_F12),
        ]
        return fKeys.contains(keyCode)
    }

    static func keyDisplayString(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: "A"
        case kVK_ANSI_B: "B"
        case kVK_ANSI_C: "C"
        case kVK_ANSI_D: "D"
        case kVK_ANSI_E: "E"
        case kVK_ANSI_F: "F"
        case kVK_ANSI_G: "G"
        case kVK_ANSI_H: "H"
        case kVK_ANSI_I: "I"
        case kVK_ANSI_J: "J"
        case kVK_ANSI_K: "K"
        case kVK_ANSI_L: "L"
        case kVK_ANSI_M: "M"
        case kVK_ANSI_N: "N"
        case kVK_ANSI_O: "O"
        case kVK_ANSI_P: "P"
        case kVK_ANSI_Q: "Q"
        case kVK_ANSI_R: "R"
        case kVK_ANSI_S: "S"
        case kVK_ANSI_T: "T"
        case kVK_ANSI_U: "U"
        case kVK_ANSI_V: "V"
        case kVK_ANSI_W: "W"
        case kVK_ANSI_X: "X"
        case kVK_ANSI_Y: "Y"
        case kVK_ANSI_Z: "Z"
        case kVK_ANSI_0, kVK_ANSI_Keypad0: "0"
        case kVK_ANSI_1, kVK_ANSI_Keypad1: "1"
        case kVK_ANSI_2, kVK_ANSI_Keypad2: "2"
        case kVK_ANSI_3, kVK_ANSI_Keypad3: "3"
        case kVK_ANSI_4, kVK_ANSI_Keypad4: "4"
        case kVK_ANSI_5, kVK_ANSI_Keypad5: "5"
        case kVK_ANSI_6, kVK_ANSI_Keypad6: "6"
        case kVK_ANSI_7, kVK_ANSI_Keypad7: "7"
        case kVK_ANSI_8, kVK_ANSI_Keypad8: "8"
        case kVK_ANSI_9, kVK_ANSI_Keypad9: "9"
        case kVK_ANSI_Minus: "-"
        case kVK_ANSI_Equal: "="
        case kVK_ANSI_LeftBracket: "["
        case kVK_ANSI_RightBracket: "]"
        case kVK_ANSI_Backslash: "\\"
        case kVK_ANSI_Semicolon: ";"
        case kVK_ANSI_Quote: "'"
        case kVK_ANSI_Comma: ","
        case kVK_ANSI_Period: "."
        case kVK_ANSI_Slash: "/"
        case kVK_ANSI_Grave: "`"
        case kVK_Space: "Space"
        case kVK_Return: "↩"
        case kVK_Tab: "⇥"
        case kVK_Delete: "⌫"
        case kVK_ForwardDelete: "⌦"
        case kVK_LeftArrow: "←"
        case kVK_RightArrow: "→"
        case kVK_UpArrow: "↑"
        case kVK_DownArrow: "↓"
        case kVK_F1: "F1"
        case kVK_F2: "F2"
        case kVK_F3: "F3"
        case kVK_F4: "F4"
        case kVK_F5: "F5"
        case kVK_F6: "F6"
        case kVK_F7: "F7"
        case kVK_F8: "F8"
        case kVK_F9: "F9"
        case kVK_F10: "F10"
        case kVK_F11: "F11"
        case kVK_F12: "F12"
        default: "Key(\(keyCode))"
        }
    }
}
