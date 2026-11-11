// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BilingualBopomofo",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "BilingualBopomofoEngine", targets: ["BilingualBopomofoEngine"]),
        .library(name: "BilingualBopomofoIMK", targets: ["BilingualBopomofoIMK"]),
        .executable(name: "Mixduo", targets: ["BilingualBopomofo"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "BilingualBopomofoEngine",
            path: "Sources/Engine",
            resources: [.copy("Resources/lexicon.tsv")]
        ),
        .target(
            name: "BilingualBopomofoIMK",
            dependencies: ["BilingualBopomofoEngine"],
            path: "Sources/IMKApp"
        ),
        .executableTarget(
            name: "BilingualBopomofo",
            dependencies: ["BilingualBopomofoEngine", "BilingualBopomofoIMK"],
            path: "Sources/Executable"
        ),
        .testTarget(
            name: "BilingualBopomofoTests",
            dependencies: ["BilingualBopomofoEngine", "BilingualBopomofoIMK"],
            path: "Tests"
        ),
    ]
)
