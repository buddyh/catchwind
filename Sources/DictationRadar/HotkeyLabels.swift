import Carbon.HIToolbox
import DictationCore

/// How the hotkey reads in the app, with keys named by the current keyboard layout.
@MainActor
extension Hotkey {
    /// One label per keycap.
    var keycaps: [String] {
        switch self {
        case let .preset(choice): [choice.symbol]
        case let .custom(shortcut): shortcut.keycaps(keyName: KeyboardLayout.keyName)
        }
    }

    /// For sentences: "Right Option" or "⌃⌥D".
    var label: String {
        switch self {
        case let .preset(choice): choice.displayName
        case let .custom(shortcut): shortcut.displayName(keyName: KeyboardLayout.keyName)
        }
    }

    /// For VoiceOver.
    var spokenName: String {
        switch self {
        case let .preset(choice): choice.displayName
        case let .custom(shortcut): shortcut.spokenName(keyName: KeyboardLayout.keyName)
        }
    }
}

enum KeyboardLayout {
    /// What the key prints in the current layout, or its US name.
    static func keyName(_ keyCode: Int64) -> String {
        ShortcutKeys.fixedName(keyCode) ?? character(keyCode) ?? ShortcutKeys.name(keyCode)
    }

    private static func character(_ keyCode: Int64) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { raw in
            UCKeyTranslate(raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(keyCode),
                           UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: chars, count: length)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)).uppercased()
        return text.isEmpty ? nil : text
    }
}

/// The keyboard shortcuts macOS has turned on right now (System Settings > Keyboard).
enum SystemShortcuts {
    static func enabled() -> Set<CustomShortcut> {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let entries = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        var result: Set<CustomShortcut> = []
        for entry in entries {
            guard entry[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                  let code = entry[kHISymbolicHotKeyCode as String] as? Int, code != 0xFFFF,
                  let modifiers = entry[kHISymbolicHotKeyModifiers as String] as? Int else { continue }
            result.insert(CustomShortcut(keyCode: Int64(code), modifiers: ShortcutModifiers(carbon: modifiers)))
        }
        return result
    }
}
