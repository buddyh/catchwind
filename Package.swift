// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "dictation-radar",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DictationRadar", targets: ["DictationRadar"]),
    ],
    dependencies: [
        // App updates. Pinned exactly, because the framework ships inside the app.
        // SwiftPM names this package after its folder, so a checkout folder called
        // "sparkle" clashes with this dependency and doesn't build.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        // transcribe.cpp v0.6.0, fetched and checksum-verified by scripts/fetch-engine.sh.
        .binaryTarget(name: "CTranscribe", path: "vendor/TranscribeCpp.xcframework"),

        // Vendored MIT Swift wrapper from transcribe.cpp (see Sources/TranscribeCpp/VENDORED.md).
        .target(
            name: "TranscribeCpp",
            dependencies: ["CTranscribe"],
            exclude: ["LICENSE", "THIRD-PARTY-LICENSES.md", "VENDORED.md"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedLibrary("z"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Foundation"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
            ]
        ),

        // Pure logic with no AppKit: state machine, insertion and clipboard rules,
        // and later the benchmark radar. Everything here is unit tested.
        .target(name: "DictationCore"),
        .systemLibrary(name: "CSherpa"),

        .executableTarget(
            name: "DictationRadar",
            dependencies: [
                "DictationCore",
                "TranscribeCpp",
                "CSherpa",
                .product(name: "Sparkle", package: "Sparkle"),
            ]
        ),

        // The tests read Fixtures from the source tree, so it is not a bundle resource.
        .testTarget(name: "DictationCoreTests", dependencies: ["DictationCore"], exclude: ["Fixtures"]),
        .testTarget(name: "DictationAppTests", dependencies: ["DictationRadar", "DictationCore", "TranscribeCpp"]),
    ]
)
