// swift-tools-version: 6.2
import PackageDescription

/// Candidate SDKs stay outside the app and ValidationHarness dependency graphs.
let package = Package(
    name: "LLMPolishBench",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.32.3"),
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.32.3"),
        .package(url: "https://github.com/huggingface/swift-transformers", exact: "1.4.0")
    ],
    targets: [
        .executableTarget(
            name: "LLMPolishBench",
            dependencies: [
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "Tokenizers", package: "swift-transformers")
            ]
        ),
        .testTarget(name: "LLMPolishBenchTests", dependencies: ["LLMPolishBench"])
    ]
)
