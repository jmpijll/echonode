// swift-tools-version: 5.10
import PackageDescription

/// M46's isolated candidate-model sandbox. Qwen3-ASR is benchmarked through
/// the community `speech-swift` package (Apache 2.0), which depends on the
/// OLD standalone `argmaxinc/WhisperKit` repo — the main ValidationHarness
/// pins the `argmax-oss-swift` monorepo that superseded it, and SPM refuses
/// both in one graph (duplicate product names). Hence this deliberately
/// separate package: a candidate column can never destabilize the main
/// harness, which is the right shape for the standing "model watch"
/// practice anyway — candidates audition out here, and only earn a place in
/// the main harness (or the app) if the numbers justify it.
///
/// Reads the same `.corpus/` audio the main harness generates; emits
/// `qwen3-report.json` in the same record shape so results merge trivially.
let package = Package(
    name: "Qwen3Bench",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(url: "https://github.com/soniqo/speech-swift", branch: "main")
    ],
    targets: [
        .executableTarget(
            name: "Qwen3Bench",
            dependencies: [
                .product(name: "Qwen3ASR", package: "speech-swift")
            ]
        ),
        // M47: Meta Omnilingual ASR (CTC-300M CoreML) candidate column —
        // same manifest in, same record shape out.
        .executableTarget(
            name: "OmniBench",
            dependencies: [
                .product(name: "OmnilingualASR", package: "speech-swift")
            ]
        ),
        // M47 owner-directed spike: is Qwen3-ASR's shipped "StreamingASR"
        // (VAD-guided segmentation + periodic re-transcription) reliable
        // enough on real dictation-length audio to justify a 6th engine?
        .executableTarget(
            name: "Qwen3StreamSpike",
            dependencies: [
                .product(name: "Qwen3ASR", package: "speech-swift")
            ]
        )
    ]
)
