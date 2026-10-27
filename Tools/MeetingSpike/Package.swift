// swift-tools-version: 6.2
import PackageDescription

/// Throwaway research spike for docs/research/2026-10-local-meeting-notes.md
/// (issue #48). A standalone package so nothing here enters the app target,
/// `make build`, or ValidationHarness's dependency graph. FluidAudio is pinned to
/// the same version the app ships. Reads local files only; the one thing it ever
/// downloads is the small offline-diarizer model set (~25 MB).
let package = Package(
    name: "MeetingSpike",
    platforms: [.macOS("26.4")],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.17.7", traits: [])
    ],
    targets: [
        .executableTarget(
            name: "MeetingSpike",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]
        )
    ]
)
