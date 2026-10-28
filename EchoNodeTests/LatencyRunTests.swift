#if DEBUG
    @testable import EchoNode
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
