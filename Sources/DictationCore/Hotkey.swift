import Foundation

/// The dictation key: one of the presets, or a shortcut the user recorded.
public enum Hotkey: Hashable, Sendable {
    case preset(HotkeyChoice)
    case custom(CustomShortcut)

    public static let standard = Hotkey.preset(.rightOption)

    /// True when no ordinary key is involved, so other apps still see the press.
    var isModifierOnly: Bool {
        switch self {
        case .preset: true
        case let .custom(shortcut): shortcut.keyCode == nil
        }
    }
}

/// The saved form. A preset keeps the plain name that older versions wrote
/// ("rightOption"), so saved choices keep working. A custom shortcut looks
/// like "custom:control+option:2", with the key code last ("-" for none).
extension Hotkey: RawRepresentable {
    private static let customPrefix = "custom"

    public var rawValue: String {
        switch self {
        case let .preset(choice): return choice.rawValue
        case let .custom(shortcut):
            let modifiers = shortcut.modifiers.entries.map(\.token).joined(separator: "+")
            return [Self.customPrefix, modifiers, shortcut.keyCode.map(String.init) ?? "-"].joined(separator: ":")
        }
    }

    /// Nil for anything unreadable or unsafe, such as a plain letter key.
    public init?(rawValue: String) {
        if let choice = HotkeyChoice(rawValue: rawValue) {
            self = .preset(choice)
            return
        }
        let parts = rawValue.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts[0] == Self.customPrefix else { return nil }
        var modifiers: ShortcutModifiers = []
        for token in parts[1].split(separator: "+") {
            guard let entry = ShortcutModifiers.ordered.first(where: { $0.token == token }) else { return nil }
            modifiers.insert(entry.modifier)
        }
        var keyCode: Int64?
        if parts[2] != "-" {
            guard let code = Int64(parts[2]) else { return nil }
            keyCode = code
        }
        let shortcut = CustomShortcut(keyCode: keyCode, modifiers: modifiers)
        guard shortcut.problem() == nil else { return nil }
        self = .custom(shortcut)
    }
}

/// The saved hotkey, and the last custom shortcut, so that trying a preset
/// doesn't lose it.
public struct HotkeyPreference: Equatable, Sendable {
    public private(set) var hotkey: Hotkey
    public private(set) var custom: CustomShortcut?

    static let hotkeyKey = "Hotkey" // also written by versions that had only presets
    static let customKey = "CustomHotkey"

    public init(hotkey: Hotkey = .standard, custom: CustomShortcut? = nil) {
        self.hotkey = hotkey
        self.custom = custom
        if case let .custom(shortcut) = hotkey { self.custom = shortcut }
    }

    public init(defaults: UserDefaults) {
        var custom: CustomShortcut?
        if case let .custom(shortcut)? = defaults.string(forKey: Self.customKey).flatMap(Hotkey.init(rawValue:)) {
            custom = shortcut
        }
        self.init(hotkey: defaults.string(forKey: Self.hotkeyKey).flatMap(Hotkey.init(rawValue:)) ?? .standard,
                  custom: custom)
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(hotkey.rawValue, forKey: Self.hotkeyKey)
        defaults.set(custom.map { Hotkey.custom($0).rawValue }, forKey: Self.customKey)
    }

    public mutating func select(_ hotkey: Hotkey) {
        self = HotkeyPreference(hotkey: hotkey, custom: custom)
    }

    /// Back to Right Option, and forget the custom shortcut.
    public mutating func reset() {
        self = HotkeyPreference()
    }
}
