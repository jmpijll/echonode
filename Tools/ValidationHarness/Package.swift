// swift-tools-version: 6.2
import PackageDescription

/// M44's validation harness — a real, checked-in tool (unlike the throwaway
/// spikes M23/M38/M39/M41/M42 each used and deleted), because a 100+-sample
/// gauntlet across every engine is worth being able to re-run, not a
/// one-shot script. Deliberately a standalone package outside EchoNode.xcodeproj
/// (project.yml only globs EchoNode/ and EchoNodeTests/, so this is invisible
/// to `xcodegen generate`) — it links the exact same pinned FluidAudio/
/// WhisperKit revisions the app itself ships, so results reflect the real
/// shipped code, not a different version. Run via `swift run -c release
/// ValidationHarness` from this directory; see the top of
/// HarnessCore/Harness.swift for what it does and where output lands. Never
/// invoked by `make build`/`make test` — it needs real downloaded models and
/// real audio synthesis, neither available in CI.
///
/// Five targets keep the pieces independently checkable:
///   - HarnessGate: the pure, dependency-free regression-gate decision (has
///     offline tests; no models, no SDKs).
///   - HarnessCore: the shared engine-loading, corpus and bench code (tests
///     check the canonical regression manifest against the checked-in corpus).
///   - ValidationHarness: the standing validation executable.
///   - ValidationHarnessResearch: parked M50/M52 experiments, kept out of the
///     default executable but buildable and runnable on their own.
let package = Package(
    name: "ValidationHarness",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.7", traits: ["Diarizer"]),
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift", exact: "1.1.1")
    ],
    targets: [
        .target(name: "HarnessGate"),
        .target(
            name: "HarnessCore",
            dependencies: [
                "HarnessGate",
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "WhisperKit", package: "argmax-oss-swift")
            ],
            swiftSettings: [.define("VALIDATION_HARNESS")]
        ),
        .executableTarget(name: "ValidationHarness", dependencies: ["HarnessCore"]),
        .executableTarget(name: "ValidationHarnessResearch", dependencies: ["HarnessCore"]),
        .testTarget(name: "HarnessGateTests", dependencies: ["HarnessGate"]),
        .testTarget(name: "HarnessCoreTests", dependencies: ["HarnessCore", "HarnessGate"])
    ]
)
