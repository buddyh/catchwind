import Foundation

/// How long the microphone may stay on when no key is held.
public enum HandsFreeLimit: String, CaseIterable, Sendable {
    case fiveMinutes = "5min"
    case fifteenMinutes = "15min"
    case thirtyMinutes = "30min"
    case unlimited

    public static let standard = HandsFreeLimit.fifteenMinutes

    /// A saved value. Anything missing or unknown gives the standard limit.
    public init(saved: String?) { self = saved.flatMap(Self.init(rawValue:)) ?? .standard }

    /// Nil means no limit.
    public var seconds: TimeInterval? {
        switch self {
        case .fiveMinutes: 5 * 60
        case .fifteenMinutes: 15 * 60
        case .thirtyMinutes: 30 * 60
        case .unlimited: nil
        }
    }

    public var displayName: String {
        switch self {
        case .fiveMinutes: "5 minutes"
        case .fifteenMinutes: "15 minutes"
        case .thirtyMinutes: "30 minutes"
        case .unlimited: "No limit"
        }
    }
}

public enum DictationLanguage {
    public static let standard = "en"

    /// The language to transcribe in: the chosen one when the model has it, else
    /// English, else the model's first. An empty list means any language works.
    public static func resolve(_ chosen: String, modelLanguages: [String]) -> String {
        if modelLanguages.isEmpty || modelLanguages.contains(chosen) { return chosen }
        return modelLanguages.contains(standard) ? standard : modelLanguages[0]
    }

    /// e.g. "French", in the user's own language.
    public static func name(_ code: String, locale: Locale = .current) -> String {
        locale.localizedString(forLanguageCode: code)?.capitalized(with: locale) ?? code
    }
}
