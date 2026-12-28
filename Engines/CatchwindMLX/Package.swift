// swift-tools-version: 6.4
import PackageDescription

// The preparation script resolves the pinned, offline-only source subset.
// MLX's prebuilt, library-evolution-enabled modules expose non-frozen enums.
// Compile upstream MLX Audio in its compatible Swift 5 language mode.
let source = ".dependencies/"
let mlxAudio = source + "mlx-audio-swift/Sources/"
let transformers = source + "swift-transformers/Sources/"
let numerics = Target.Dependency.product(name: "Numerics", package: "swift-numerics")
let compatibility: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "CatchwindMLX",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: source + "swift-collections"),
        .package(path: source + "swift-numerics"),
    ],
    targets: [
        .target(name: "Jinja", dependencies: [
            .product(name: "OrderedCollections", package: "swift-collections"),
        ], path: source + "swift-jinja/Sources/Jinja"),
        .target(name: "yyjson", path: source + "yyjson", sources: ["src"], publicHeadersPath: "src"),
        .target(name: "Hub", dependencies: ["Jinja", "yyjson"], path: transformers + "Hub",
                swiftSettings: compatibility),
        .target(name: "Tokenizers", dependencies: ["Jinja", "Hub"], path: transformers + "Tokenizers",
                swiftSettings: compatibility),
        .target(name: "MLXFast", dependencies: [numerics], path: source + "mlx-swift/Source/MLXFast",
                swiftSettings: compatibility),
        .target(name: "MLXAudioCore", dependencies: [numerics, "MLXFast"],
                path: mlxAudio + "MLXAudioCore", swiftSettings: compatibility),
        .target(name: "MLXAudioSTT", dependencies: [numerics, "MLXAudioCore", "MLXFast", "Hub", "Tokenizers"],
                path: mlxAudio + "MLXAudioSTT", swiftSettings: compatibility),
        .executableTarget(
            name: "CatchwindMLX", dependencies: [numerics, "MLXAudioSTT"], path: "Sources",
            linkerSettings: [.linkedFramework("Cmlx"), .linkedFramework("MLX"), .linkedFramework("MLXNN")]
        )
    ]
)
