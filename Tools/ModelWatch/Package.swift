// swift-tools-version: 6.2
import PackageDescription

/// Standing candidate-model sandbox for FluidAudio-backed speech models
/// (started 2026-10 for NVIDIA Nemotron 3.5 Transcribe). Pinned to its own
/// FluidAudio version, usually newer than the app's, so a candidate can be
/// measured before the app or the main harness bumps — same isolation rule as
/// Qwen3Bench. Candidates audition here and only earn a place in the app if the
/// numbers justify it.
///
/// Reads the manifest the main harness exports (`export-manifest`) and writes
/// `modelwatch-<mode>-report.json` in the bench record shape.
let package = Package(
    name: "ModelWatch",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.3", traits: ["Diarizer"])
    ],
    targets: [
        .executableTarget(
            name: "ModelWatch",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]
        ),
        .testTarget(name: "ModelWatchTests", dependencies: ["ModelWatch"])
    ]
)
