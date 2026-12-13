// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Axel",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Axel", targets: ["Axel"])
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.33.0")),
        .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.9.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0"),
        .package(url: "https://github.com/jpsim/Yams", from: "6.3.0"),
    ],
    targets: [
        .target(
            name: "AxelData",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(
            name: "AxelCore",
            dependencies: ["AxelData", .product(name: "Yams", package: "Yams")]
        ),
        .target(
            name: "AxelMLX",
            dependencies: [
                "AxelCore",
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ]
        ),
        .target(
            name: "AxelMCP",
            dependencies: ["AxelCore", "AxelData"]
        ),
        .target(
            name: "AxelKit",
            dependencies: ["AxelCore", "AxelData", "AxelMLX", "AxelMCP"]
        ),
        .executableTarget(
            name: "Axel",
            dependencies: ["AxelKit"]
        ),
        .target(
            name: "AxelTestSupport",
            dependencies: ["AxelCore", "AxelData"],
            path: "Tests/AxelTestSupport",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(name: "AxelDataTests", dependencies: ["AxelData", "AxelTestSupport"]),
        .testTarget(name: "AxelCoreTests", dependencies: ["AxelCore", "AxelTestSupport"]),
        .testTarget(name: "AxelMCPTests", dependencies: ["AxelMCP", "AxelTestSupport"]),
        .testTarget(name: "AxelMLXTests", dependencies: ["AxelMLX", "AxelTestSupport"]),
        .testTarget(name: "AxelKitTests", dependencies: ["AxelKit", "AxelTestSupport"]),
    ],
    swiftLanguageModes: [.v5]
)
