import Foundation

/// The largest download the radar may suggest, as the user picks it in Settings.
public enum RadarSizeLimit: String, CaseIterable, Sendable {
    case oneGB = "1GB"
    case twoGB = "2GB"
    case threeGB = "3GB"
    case unlimited

    public static let standard = RadarSizeLimit.oneGB

    /// A saved value. Anything missing or unknown gives the standard limit.
    public init(saved: String?) {
        self = saved.flatMap(Self.init(rawValue:)) ?? .standard
    }

    public var maxBytes: Int64 {
        let gib: Int64 = 1_073_741_824
        return switch self {
        case .oneGB: gib
        case .twoGB: 2 * gib
        case .threeGB: 3 * gib
        case .unlimited: .max
        }
    }

    public var displayName: String {
        switch self {
        case .oneGB: "1 GB"
        case .twoGB: "2 GB"
        case .threeGB: "3 GB"
        case .unlimited: "No limit"
        }
    }
}
