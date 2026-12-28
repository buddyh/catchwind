import Foundation

/// The keys the user can pick for dictation. Each is a modifier on the right
/// side of the keyboard (or Fn), so it doesn't clash with normal typing.
public enum HotkeyChoice: String, CaseIterable, Codable, Sendable {
    case rightOption
    case rightCommand
    case rightControl
    case fn

    /// The virtual key code macOS reports in a flagsChanged event.
    public var keyCode: Int64 {
        switch self {
        case .rightOption: 61
        case .rightCommand: 54
        case .rightControl: 62
        case .fn: 63
        }
    }

    public var displayName: String {
        switch self {
        case .rightOption: "Right Option"
        case .rightCommand: "Right Command"
        case .rightControl: "Right Control"
        case .fn: "Fn"
        }
    }

    /// The key glyph, for compact labels.
    public var symbol: String {
        switch self {
        case .rightOption: "⌥"
        case .rightCommand: "⌘"
        case .rightControl: "⌃"
        case .fn: "fn"
        }
    }
}

/// How the hotkey starts and stops a recording.
public enum HotkeyMode: String, CaseIterable, Codable, Sendable {
    /// Record while the key is held down.
    case hold
    /// Press once to start, press again to stop.
    case toggle

    public var displayName: String {
        switch self {
        case .hold: "Hold to talk"
        case .toggle: "Press to start and stop"
        }
    }
}
