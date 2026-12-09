// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Mixduo",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "MixduoEngine", targets: ["MixduoEngine"]),
        .library(name: "MixduoIMK", targets: ["MixduoIMK"]),
        .executable(name: "Mixduo", targets: ["Mixduo"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "MixduoEngine",
            path: "Sources/Engine",
            resources: [.copy("Resources/lexicon.tsv"), .copy("Resources/english.tsv"), .copy("Resources/bigram.tsv")]
        ),
        .target(
            name: "MixduoIMK",
            dependencies: ["MixduoEngine"],
            path: "Sources/IMKApp"
        ),
        .executableTarget(
            name: "Mixduo",
            dependencies: ["MixduoEngine", "MixduoIMK"],
            path: "Sources/Executable"
        ),
        .testTarget(
            name: "MixduoTests",
            dependencies: ["MixduoEngine", "MixduoIMK"],
            path: "Tests",
            exclude: ["Fixtures"]  // read from the source tree via #filePath, not bundled
        ),
    ]
)
