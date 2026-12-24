import AppKit
import Carbon
import SwiftUI

extension HotKeyBinding {
    /// The key as a menu item needs it; nil for a key that menus cannot show.
    public var menuKey: String? {
        let special: [Int: String] = [
            kVK_Space: " ", kVK_Return: "\r", kVK_Tab: "\t", kVK_Delete: "\u{8}",
            kVK_ForwardDelete: Self.functionKey(NSDeleteFunctionKey),
            kVK_LeftArrow: Self.functionKey(NSLeftArrowFunctionKey), kVK_RightArrow: Self.functionKey(NSRightArrowFunctionKey),
            kVK_UpArrow: Self.functionKey(NSUpArrowFunctionKey), kVK_DownArrow: Self.functionKey(NSDownArrowFunctionKey),
        ]
        if let key = special[Int(keyCode)] { return key }
        let name = Self.keyDisplayString(for: keyCode)
        if name.count == 1 { return name.lowercased() }
        if name.hasPrefix("F"), let number = Int(name.dropFirst()) { return Self.functionKey(NSF1FunctionKey + number - 1) }
        return nil
    }

    public var menuModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }

    public var keyboardShortcut: KeyboardShortcut? {
        guard let character = menuKey?.first else { return nil }
        var modifiers: SwiftUI.EventModifiers = []
        if menuModifiers.contains(.control) { modifiers.insert(.control) }
        if menuModifiers.contains(.option) { modifiers.insert(.option) }
        if menuModifiers.contains(.shift) { modifiers.insert(.shift) }
        if menuModifiers.contains(.command) { modifiers.insert(.command) }
        return KeyboardShortcut(KeyEquivalent(character), modifiers: modifiers)
    }

    private static func functionKey(_ code: Int) -> String {
        UnicodeScalar(UInt32(code)).map { String(Character($0)) } ?? ""
    }
}

extension NSMenuItem {
    /// Shows a global shortcut in the menu's shortcut column; nil (not registered) shows none.
    @MainActor
    public func showGlobalShortcut(_ binding: HotKeyBinding?) {
        keyEquivalent = binding?.menuKey ?? ""
        keyEquivalentModifierMask = keyEquivalent.isEmpty ? [] : binding?.menuModifiers ?? []
    }
}
