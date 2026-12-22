import Foundation

/// Modifier keys in a custom shortcut. Left and right count as the same key.
public struct ShortcutModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let fn = ShortcutModifiers(rawValue: 1 << 0)
    public static let control = ShortcutModifiers(rawValue: 1 << 1)
    public static let option = ShortcutModifiers(rawValue: 1 << 2)
    public static let shift = ShortcutModifiers(rawValue: 1 << 3)
    public static let command = ShortcutModifiers(rawValue: 1 << 4)

    /// In the order macOS shows them.
    static let ordered: [(modifier: ShortcutModifiers, token: String, symbol: String, name: String, flag: UInt64)] = [
        (.fn, "fn", "fn", "Fn", ModifierFlags.secondaryFn),
        (.control, "control", "⌃", "Control", ModifierFlags.control),
        (.option, "option", "⌥", "Option", ModifierFlags.option),
        (.shift, "shift", "⇧", "Shift", ModifierFlags.shift),
        (.command, "command", "⌘", "Command", ModifierFlags.command),
    ]

    /// The modifiers held in an event's flags. Caps Lock is ignored.
    /// macOS sets the Fn flag by itself on function, arrow and similar keys, so
    /// for those `keyCode`s it doesn't mean that Fn is held.
    public init(flags: UInt64, keyCode: Int64? = nil) {
        var result: ShortcutModifiers = []
        for entry in Self.ordered where flags & entry.flag != 0 { result.insert(entry.modifier) }
        if let keyCode, ShortcutKeys.setsFnFlag(keyCode) { result.remove(.fn) }
        self = result
    }

    /// Modifiers in Carbon's format, which macOS uses for its own shortcuts.
    public init(carbon: Int) {
        var result: ShortcutModifiers = []
        if carbon & 0x0100 != 0 { result.insert(.command) }
        if carbon & 0x0200 != 0 { result.insert(.shift) }
        if carbon & 0x0800 != 0 { result.insert(.option) }
        if carbon & 0x1000 != 0 { result.insert(.control) }
        if carbon & 0x20000 != 0 { result.insert(.fn) }
        self = result
    }

    var entries: [(modifier: ShortcutModifiers, token: String, symbol: String, name: String, flag: UInt64)] {
        Self.ordered.filter { contains($0.modifier) }
    }

    /// Modifiers that normal typing doesn't use alone. Shift only makes capitals.
    var strongCount: Int { subtracting(.shift).entries.count }

    /// One label per keycap.
    public var symbols: [String] { entries.map(\.symbol) }
}

/// Facts about virtual key codes. A key code names a physical key position,
/// so a shortcut stays on the same key when the keyboard layout changes.
public enum ShortcutKeys {
    static let functionKeys: [Int64: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]
    static let namedKeys: [Int64: String] = [
        36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Esc", 71: "Clear", 76: "Enter",
        114: "Help", 115: "Home", 116: "Page Up", 117: "Forward Delete", 119: "End", 121: "Page Down",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        65: "Keypad .", 67: "Keypad *", 69: "Keypad +", 75: "Keypad /", 78: "Keypad -", 81: "Keypad =",
        82: "Keypad 0", 83: "Keypad 1", 84: "Keypad 2", 85: "Keypad 3", 86: "Keypad 4", 87: "Keypad 5",
        88: "Keypad 6", 89: "Keypad 7", 91: "Keypad 8", 92: "Keypad 9",
    ]
    /// The US layout, used when the current layout has no name for a key.
    static let ansiKeys: [Int64: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W",
        14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
        26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J",
        39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 50: "`",
    ]
    static let modifierKeyCodes: Set<Int64> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
    public static let space: Int64 = 49
    public static let capsLock: Int64 = 57
    /// Sent as an extra key press when the Fn (Globe) key is tapped.
    static let globe: Int64 = 179

    static func setsFnFlag(_ keyCode: Int64) -> Bool {
        functionKeys[keyCode] != nil || (114...117).contains(keyCode) || keyCode == 119 || (121...126).contains(keyCode)
    }

    /// The name of a key that is the same in every layout, or nil for a
    /// character key, whose label depends on the layout.
    public static func fixedName(_ keyCode: Int64) -> String? {
        functionKeys[keyCode] ?? namedKeys[keyCode]
    }

    public static func name(_ keyCode: Int64) -> String {
        fixedName(keyCode) ?? ansiKeys[keyCode] ?? "Key \(keyCode)"
    }
}

/// A shortcut the user recorded: modifiers with a key, a function key alone,
/// or two or more modifiers with no key.
public struct CustomShortcut: Hashable, Sendable {
    public let keyCode: Int64?
    public let modifiers: ShortcutModifiers

    public init(keyCode: Int64?, modifiers: ShortcutModifiers) {
        self.keyCode = keyCode
        if let keyCode, ShortcutKeys.setsFnFlag(keyCode) {
            self.modifiers = modifiers.subtracting(.fn)
        } else {
            self.modifiers = modifiers
        }
    }

    /// One label per keycap, such as ["⌃", "⌥", "D"].
    public func keycaps(keyName: (Int64) -> String = ShortcutKeys.name) -> [String] {
        modifiers.symbols + (keyCode.map { [keyName($0)] } ?? [])
    }

    /// Compact text for labels, such as "⌃⌥D".
    public func displayName(keyName: (Int64) -> String = ShortcutKeys.name) -> String {
        let caps = keycaps(keyName: keyName)
        // "⌃⌥D" reads well, "fnSpace" and "⌥Space" don't.
        return zip(caps, caps.dropFirst()).reduce(caps.first ?? "") { text, pair in
            text + (pair.0.count > 1 || pair.1.count > 1 ? " " : "") + pair.1
        }
    }

    /// Words for VoiceOver, such as "Control Option D".
    public func spokenName(keyName: (Int64) -> String = ShortcutKeys.name) -> String {
        (modifiers.entries.map(\.name) + (keyCode.map { [keyName($0)] } ?? [])).joined(separator: " ")
    }
}

// MARK: Validation

extension CustomShortcut {
    /// Why a shortcut can't be used.
    public enum Problem: Equatable, Sendable {
        case empty
        case escape
        case capsLock
        case unsupportedKey
        case needsModifier       // a plain key: it would capture typing
        case needsMoreModifiers  // one modifier and a key: typing or app shortcuts
        case singleModifier
        case usedByMacOS
        case usedByApps

        public var message: String {
            switch self {
            case .empty: "Press a shortcut."
            case .escape: "Escape cancels dictation, so it can't be part of the shortcut."
            case .capsLock: "Caps Lock isn't supported. Try another key."
            case .unsupportedKey: "That key isn't supported. Try another one."
            case .needsModifier: "That key is used for typing. Hold two of Control, Option, Command or Fn with it."
            case .needsMoreModifiers: "Typing and other apps use that shortcut. Add another of Control, Option, Command or Fn."
            case .singleModifier: "One modifier alone is only available as a preset. Add another modifier or a key."
            case .usedByMacOS: "macOS already uses that shortcut. Try another one, or turn it off in System Settings > Keyboard."
            case .usedByApps: "Most Mac apps use that shortcut. Try another one."
            }
        }
    }

    /// Two-modifier shortcuts that macOS or most apps use, and that macOS
    /// doesn't list among its own configurable shortcuts.
    static let commonShortcuts: Set<CustomShortcut> = [
        .init(keyCode: 12, modifiers: [.control, .command]),         // Lock Screen
        .init(keyCode: 12, modifiers: [.option, .shift, .command]),  // Log Out now
        .init(keyCode: 49, modifiers: [.control, .command]),         // Emoji & Symbols
        .init(keyCode: 3, modifiers: [.control, .command]),          // Full Screen
        .init(keyCode: 4, modifiers: [.option, .command]),           // Hide Others
        .init(keyCode: 13, modifiers: [.option, .command]),          // Close All
        .init(keyCode: 46, modifiers: [.option, .command]),          // Minimize All
        .init(keyCode: 9, modifiers: [.option, .command]),           // Paste Style, Move Item Here
        .init(keyCode: 9, modifiers: [.option, .shift, .command]),   // Paste and Match Style
    ]

    /// The first reason this shortcut can't be used, or nil if it's fine.
    /// `system` holds the shortcuts macOS has turned on right now.
    public func problem(system: Set<CustomShortcut> = []) -> Problem? {
        guard let keyCode else {
            if modifiers.isEmpty { return .empty }
            return modifiers.strongCount >= 2 ? nil : .singleModifier
        }
        if keyCode == HotkeyTracker.escapeKeyCode { return .escape }
        if keyCode == ShortcutKeys.capsLock { return .capsLock }
        // Media keys and unknown keys have no name, and may never send a key-up.
        guard !ShortcutKeys.modifierKeyCodes.contains(keyCode), (0..<128).contains(keyCode) else { return .unsupportedKey }
        if ShortcutKeys.functionKeys[keyCode] == nil {
            let needed = keyCode == ShortcutKeys.space ? 1 : 2
            if modifiers.strongCount == 0 { return .needsModifier }
            if modifiers.strongCount < needed { return .needsMoreModifiers }
        }
        if system.contains(self) { return .usedByMacOS }
        if Self.commonShortcuts.contains(self) { return .usedByApps }
        return nil
    }
}
