#if DEBUG
    @testable import EchoNode
    import Foundation
    import Testing

    @MainActor struct LatencyRunTests {
        @Test func refusesTheInstalledBundleAndAnUnbundledProcess() {
            let arguments = [LatencyRun.argument, "parakeetUltra", "/tmp/clip.wav"]
            #expect(throws: LatencyRun.Failure.self) { try LatencyRun.Configuration.parse(arguments, bundleID: "com.jmpijll.EchoNode") }
            #expect(throws: LatencyRun.Failure.self) { try LatencyRun.Configuration.parse(arguments, bundleID: nil) }
        }

        @Test func readsOnlyExplicitEngineAndFileArguments() throws {
            let configuration = try LatencyRun.Configuration.parse(
                [LatencyRun.argument, "parakeetUltra", "/tmp/clip.wav", "--polish", "--reload"], bundleID: "EchoNodeLatency.Tests"
            )
            #expect(configuration.engine == .parakeetUltra)
            #expect(configuration.input.path == "/tmp/clip.wav")
            #expect(configuration.polish)
            #expect(configuration.reload)
            #expect(throws: LatencyRun.Failure.self) {
                try LatencyRun.Configuration.parse([LatencyRun.argument, "unknown", "/tmp/clip.wav"], bundleID: "EchoNodeLatency.Tests")
            }
        }

        @Test func readsIdleAndCandidateControls() throws {
            let configuration = try LatencyRun.Configuration.parse(
                [
                    LatencyRun.argument,
                    "parakeetUltra",
                    "/tmp/clip.wav",
                    "--idle-seconds=300",
                    "--recording-seconds=3",
                    "--prewarm-model",
                    "--preload-vad"
                ],
                bundleID: "EchoNodeLatency.Tests"
            )
            #expect(configuration.idleSeconds == 300)
            #expect(configuration.recordingSeconds == 3)
            #expect(configuration.prewarmModel)
            #expect(configuration.preloadVAD)
        }

        @Test(arguments: ["", "nan", "inf", "-1", "1801", "five"])
        func rejectsInvalidIdleDurations(value: String) {
            #expect(throws: LatencyRun.Failure.self) {
                try LatencyRun.Configuration.parse(
                    [LatencyRun.argument, "parakeetUltra", "/tmp/clip.wav", "--idle-seconds=\(value)"], bundleID: "EchoNodeLatency.Tests"
                )
            }
        }

        @Test(arguments: ["", "nan", "-1", "61", "five"])
        func rejectsInvalidRecordingDurations(value: String) {
            #expect(throws: LatencyRun.Failure.self) {
                try LatencyRun.Configuration.parse(
                    [LatencyRun.argument, "parakeetUltra", "/tmp/clip.wav", "--recording-seconds=\(value)"],
                    bundleID: "EchoNodeLatency.Tests"
                )
            }
        }

        @Test func ownerReplayCanUseShortSeriesWithoutChangingDefaultProbes() throws {
            let arguments = [LatencyRun.argument, "parakeetUltra", "/tmp/clip.wav"]
            let ordinary = try LatencyRun.Configuration.parse(arguments, bundleID: "EchoNodeLatency.Tests")
            #expect(!ordinary.ownerSettings)
            #expect(ordinary.repetitions == 6)
            let owner = try LatencyRun.Configuration.parse(
                arguments + ["--owner-settings", "--repetitions=2"], bundleID: "EchoNodeLatency.Tests"
            )
            #expect(owner.ownerSettings)
            #expect(owner.repetitions == 2)
        }

        @Test(arguments: ["", "0", "-1", "21", "2.5", "many"])
        func rejectsInvalidRepetitions(value: String) {
            #expect(throws: LatencyRun.Failure.self) {
                try LatencyRun.Configuration.parse(
                    [LatencyRun.argument, "parakeetUltra", "/tmp/clip.wav", "--repetitions=\(value)"],
                    bundleID: "EchoNodeLatency.Tests"
                )
            }
        }

        @Test func modelsMustBeAnExistingTemporaryCopyOutsideTheRealCache() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let real = root.appendingPathComponent("real/Models")
            let copy = root.appendingPathComponent("copy/Models")
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
            #expect(throws: (any Error).self) { try LatencyRun.modelFiles(path: nil, realModelsDirectory: real) }
            #expect(throws: (any Error).self) { try LatencyRun.modelFiles(path: real.path, realModelsDirectory: real) }
            #expect(throws: (any Error).self) {
                try LatencyRun.modelFiles(path: real.appendingPathComponent("nested").path, realModelsDirectory: real)
            }
            let files = try LatencyRun.modelFiles(path: copy.path, realModelsDirectory: real)
            #expect(!files.directory.path.hasPrefix(real.resolvingSymlinksInPath().path))
            try FileManager.default.createSymbolicLink(at: copy.appendingPathComponent("escape"), withDestinationURL: real)
            #expect(throws: (any Error).self) { try LatencyRun.modelFiles(path: copy.path, realModelsDirectory: real) }
        }

        @Test func releaseIntervalEndsOnlyOnDeliveryAndIgnoresDuplicateStops() {
            LatencySignposts.startRecording()
            LatencySignposts.beginRelease()
            LatencySignposts.beginRelease()
            LatencySignposts.inserted()
            #expect(LatencySignposts.finishRecording().map(\.name) == ["releaseToInsertion"])
            LatencySignposts.startRecording()
            LatencySignposts.beginRelease()
            LatencySignposts.abandonRelease()
            #expect(LatencySignposts.finishRecording().isEmpty)
        }

        @Test func measurementHookPairsNestedIntervalsAndResets() {
            LatencySignposts.startRecording()
            let engine = LatencySignposts.begin(.engine)
            let polish = LatencySignposts.begin(.polish)
            LatencySignposts.end(.polish, polish)
            LatencySignposts.end(.engine, engine)
            #expect(LatencySignposts.finishRecording().map(\.name) == ["polish", "engine"])
            #expect(LatencySignposts.finishRecording().isEmpty)
        }
    }
#endif
