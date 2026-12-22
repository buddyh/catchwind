// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "dictation-radar",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DictationRadar", targets: ["DictationRadar"]),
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

        .executableTarget(
            name: "DictationRadar",
            dependencies: ["DictationCore", "TranscribeCpp"]
        ),

        // The tests read Fixtures from the source tree, so it is not a bundle resource.
        .testTarget(name: "DictationCoreTests", dependencies: ["DictationCore"], exclude: ["Fixtures"]),
    ]
)
