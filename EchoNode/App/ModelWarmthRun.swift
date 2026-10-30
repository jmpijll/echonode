#if DEBUG
    import Darwin
    import Dispatch
    import FluidAudio
    import Foundation

    /// Model-only study. Never constructs the live graph or reads user state.
    @MainActor enum ModelWarmthRun {
        static let argument = "-EchoNodeModelWarmth"
        static let bundleID = "com.jmpijll.EchoNode.model-warmth"
        static let fixture = """
        Please send the updated schedule to the team tomorrow morning. We should review the remaining tasks before the meeting, \
        confirm who will handle each item, and make sure everyone has the latest version of the document.
        """

        static let longFixture = """
        We met at the office this morning to discuss the next version of the project. The first priority is to make
        the main screen easier to understand, especially for people who are opening the app for the first time. We
        agreed to remove the controls that are rarely used and move them into a separate settings window. The second
        priority is reliability. Before adding more features, we need to check what happens when the network is
        unavailable, when a request takes longer than expected, and when the user closes the window during an
        operation. Each of these situations should have a clear outcome and should preserve the work that has already
        been done. We will review the proposed changes on Friday afternoon. Please bring a short list of the issues
        you found, along with the steps needed to reproduce them. If you have time before the meeting, try the new
        build on a different computer and note any differences in behavior. After the review, we can decide which
        changes belong in the next release and which ones should wait for more testing.
        """

        struct Configuration {
            let keepPolishReady: Bool
            let command: Bool
            let longFixture: Bool
            let reuseHint: Bool
            let speakingLead: Double
            let prewarmRecording: Bool
            let alternatePrewarm: Bool
            let gaps: [Double]
            let cadence: Double
            let activeSeconds: Double
            let triggerLead: Double
            let launchLead: Double?

            static func parse(_ arguments: [String], bundleID: String?) throws -> Self {
                guard bundleID == ModelWarmthRun.bundleID else { throw Failure.isolation }
                func duration(_ name: String, default fallback: Double) throws -> Double {
                    guard let raw = arguments.first(where: { $0.hasPrefix(name + "=") }) else { return fallback }
                    guard let value = Double(raw.dropFirst(name.count + 1)), value.isFinite, value >= 0, value <= 1800 else {
                        throw Failure.arguments
                    }
                    return value
                }
                let rawGaps = arguments.first(where: { $0.hasPrefix("--gaps=") })?.dropFirst("--gaps=".count) ?? "30,60,120,300,600"
                let gaps = rawGaps.split(separator: ",", omittingEmptySubsequences: false).compactMap { Double($0) }
                guard !gaps.isEmpty, gaps.count == rawGaps.split(separator: ",", omittingEmptySubsequences: false).count,
                      gaps.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1800 }) else { throw Failure.arguments }
                if arguments.contains("--keep-polish-ready"),
                   arguments.contains("--command") || arguments.contains("--reuse-hint") ||
                   arguments.contains(where: { $0.hasPrefix("--cadence=") || $0.hasPrefix("--active-seconds=") ||
                           $0.hasPrefix("--trigger-lead=") || $0.hasPrefix("--launch-lead=")
                   }) {
                    throw Failure.arguments
                }
                return try Self(
                    keepPolishReady: arguments.contains("--keep-polish-ready"),
                    command: arguments.contains("--command"), longFixture: arguments.contains("--long"),
                    reuseHint: arguments.contains("--reuse-hint"),
                    speakingLead: duration("--speaking-lead", default: arguments.contains("--prewarm-recording") ? 3 : 0),
                    prewarmRecording: arguments.contains("--prewarm-recording"),
                    alternatePrewarm: arguments.contains("--alternate-prewarm"), gaps: gaps,
                    cadence: duration("--cadence", default: 0), activeSeconds: duration("--active-seconds", default: 0),
                    triggerLead: duration("--trigger-lead", default: 0),
                    launchLead: arguments.contains(where: { $0.hasPrefix("--launch-lead=") }) ? duration("--launch-lead", default: 0) : nil
                )
            }
        }

        enum Failure: Error { case isolation, arguments, unavailable, generation, lowPower }

        static func main() -> Never {
            AppLogger.minimumLevel = .warning
            Task {
                do {
                    let configuration = try Configuration.parse(CommandLine.arguments, bundleID: Bundle.main.bundleIdentifier)
                    if CommandLine.arguments.contains("--phase-sweep") {
                        try await ModelWarmthPhaseRun.run()
                    } else {
                        try await run(configuration)
                    }
                    exit(0)
                } catch {
                    emit("failure=\(String(describing: error))")
                    exit(2)
                }
            }
            dispatchMain()
        }

        private static func run(_ configuration: Configuration) async throws {
            let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            emitPowerState()
            guard !configuration.keepPolishReady || !lowPower || SystemPowerSource.currentType != "Battery Power" else {
                throw Failure.lowPower
            }
            let polisher = FoundationModelsPolisher()
            let command = CommandModelSession()
            let model: any DictationModelPrewarming = configuration.command ? command : polisher
            guard model.isAvailable else { throw Failure.unavailable }
            emit("study=\(configuration.command ? "command" : "polish") pid=\(ProcessInfo.processInfo.processIdentifier)")
            let cadence = configuration.keepPolishReady ? 45 : configuration.cadence
            let window = configuration.keepPolishReady ? 900 : configuration.activeSeconds
            emit("cadence=\(cadence) active_seconds=\(window) trigger_lead=\(configuration.triggerLead)")
            let input = configuration.longFixture ? longFixture : fixture
            emit("input_chars=\(input.count) reuse_hint=\(configuration.reuseHint)")
            let configurationForPolish = PolishPromptBuilder.Configuration(
                intensity: .standard, tone: .keepMyWords, languageHint: .init(text: "English", isCertain: true), standingInstruction: ""
            )
            let phase = recordingPhase(configuration, model: model, polisher: polisher)
            defer { phase.activity.warmer.stop() }
            emit("keep_polish_ready=\(configuration.keepPolishReady)")
            var lastResponseEnd: ContinuousClock.Instant?
            var responseIndex = 0
            func response(_ label: String) async throws {
                try await waitForLoad()
                let requested = configuration.prewarmRecording && (!configuration.alternatePrewarm || responseIndex.isMultiple(of: 2))
                responseIndex += 1
                let hintsBefore = await polisher.latencyRecordingPrewarmCount
                try await recordingLead(configuration, state: phase.state, warmer: phase.warmer, prewarm: requested)
                if !configuration.command {
                    await emit("recording_hints_issued=\(polisher.latencyRecordingPrewarmCount - hintsBefore)")
                }
                let age = lastResponseEnd.map { seconds(since: $0) } ?? 0
                emit("response_begin=\(label) age_seconds=\(age) prewarm_requested=\(requested)")
                let before = configuration.command ? await command.latencyResponseCount : await polisher.latencyResponseCount
                let start = ContinuousClock.now
                let result: String? = if configuration.command {
                    await command.run(instruction: "Make this text more concise.", selectedText: input)
                } else {
                    await polisher.polish(input, context: nil, configuration: configurationForPolish)
                }
                let elapsed = seconds(since: start)
                let after = configuration.command ? await command.latencyResponseCount : await polisher.latencyResponseCount
                guard let result, !result.isEmpty, after == before + 1 else { throw Failure.generation }
                emit("response=\(label) seconds=\(elapsed) chars=\(result.count)")
                lastResponseEnd = .now
                if phase.state.phase != .idle {
                    _ = phase.state.transition(to: .idle)
                }
                phase.activity.warmer.completedDictation(intensity: .standard)
            }
            try await initialResponses(configuration, model: model, response: response)
            for gap in configuration.gaps {
                try await response("seed_\(Int(gap))")
                try await idle(gap, configuration: configuration, model: model)
                try await response("idle_\(Int(gap))")
                for index in 1 ... 3 {
                    try await response("after_\(Int(gap))_warm_\(index)")
                }
            }
        }

        private static func initialResponses(
            _ configuration: Configuration, model: any DictationModelPrewarming,
            response: (String) async throws -> Void
        ) async throws {
            if let launchLead = configuration.launchLead {
                try await waitForLoad()
                let id = UUID()
                let start = ContinuousClock.now
                await hint(model, id: id, reuse: configuration.reuseHint)
                try await Task.sleep(for: .seconds(launchLead), tolerance: .zero)
                emit("launch_lead_seconds=\(seconds(since: start))")
                try await response("launch")
                await model.discardPrewarm(recordingID: id)
            } else {
                try await response("first")
            }
            for index in 1 ... 3 {
                try await response("warm_\(index)")
            }
        }

        private struct RecordingPhase {
            let state: AppState
            let warmer: DictationPrewarmer
            let activity: ModelWarmthActivity
        }

        private static func recordingPhase(
            _ configuration: Configuration, model: any DictationModelPrewarming, polisher: FoundationModelsPolisher
        ) -> RecordingPhase {
            let state = AppState()
            let activity = ModelWarmthActivity(enabled: configuration.keepPolishReady, polisher: polisher, state: state)
            let warmer = DictationPrewarmer(appState: state, polisher: model, keepWarm: activity.warmer)
            warmer.startMonitoring()
            emit("speaking_lead=\(configuration.speakingLead) prewarm_recording=\(configuration.prewarmRecording)")
            return RecordingPhase(state: state, warmer: warmer, activity: activity)
        }

        private static func recordingLead(
            _ configuration: Configuration, state: AppState, warmer: DictationPrewarmer, prewarm: Bool
        ) async throws {
            guard configuration.speakingLead > 0 else { return }
            _ = state.transition(to: .recording)
            let start = ContinuousClock.now
            if prewarm {
                warmer.beginRecording(intensity: .standard)
            }
            try await Task.sleep(for: .seconds(configuration.speakingLead), tolerance: .zero)
            emit("recording_lead_seconds=\(seconds(since: start))")
            _ = state.transition(to: .transcribing)
        }

        private static func idle(_ gap: Double, configuration: Configuration, model: any DictationModelPrewarming) async throws {
            let start = ContinuousClock.now
            let id = UUID()
            var nextHint = configuration.cadence > 0 ? 0.0 : Double.infinity
            var triggered = false
            var discarded = false
            emit("idle_begin=\(gap)")
            if configuration.cadence == 0, configuration.triggerLead == 0 {
                try await Task.sleep(for: .seconds(gap), tolerance: .zero)
                emit("idle_elapsed_seconds=\(seconds(since: start))")
                return
            }
            while seconds(since: start) < gap {
                let age = seconds(since: start)
                if !DictationPrewarmer.memoryPressureIsNormal() || !model.isAvailable {
                    await model.discardPrewarm(recordingID: id)
                }
                if configuration.triggerLead > 0, !triggered, age >= max(0, gap - configuration.triggerLead) {
                    await hint(model, id: id, reuse: configuration.reuseHint)
                    triggered = true
                }
                if age >= nextHint, age < configuration.activeSeconds {
                    await hint(model, id: id, reuse: configuration.reuseHint)
                    nextHint += configuration.cadence
                }
                if age >= configuration.activeSeconds, !discarded, configuration.cadence > 0 {
                    await model.discardPrewarm(recordingID: id)
                    emit("activity_expired_seconds=\(age)")
                    discarded = true
                }
                try await Task.sleep(for: .seconds(min(1, max(0, gap - seconds(since: start)))), tolerance: .zero)
            }
            emit("idle_elapsed_seconds=\(seconds(since: start))")
            // Keep an eligible trigger session alive until the real response consumes it.
        }

        private static func hint(_ model: any DictationModelPrewarming, id: UUID, reuse: Bool) async {
            guard DictationPrewarmer.memoryPressureIsNormal(), model.isAvailable else {
                await model.discardPrewarm(recordingID: id)
                emit("hint_skipped=pressure_or_availability")
                return
            }
            let start = ContinuousClock.now
            if reuse, let polisher = model as? FoundationModelsPolisher {
                await polisher.latencyRepeatPrewarm(recordingID: id)
            } else {
                await model.prewarm(recordingID: id)
            }
            emit("hint_seconds=\(seconds(since: start))")
        }

        private static func waitForLoad() async throws {
            while true {
                var loads = [Double](repeating: 0, count: 3)
                let count = loads.withUnsafeMutableBufferPointer { getloadavg($0.baseAddress, 3) }
                let normalPressure = DictationPrewarmer.memoryPressureIsNormal()
                emitPowerState()
                emit("loads=\(loads) pressure_normal=\(normalPressure)")
                if count == 3, loads[0] < 3, normalPressure {
                    return
                }
                try await Task.sleep(for: .seconds(30), tolerance: .zero)
            }
        }

        private static func seconds(since start: ContinuousClock.Instant) -> Double {
            let duration = start.duration(to: .now).components
            return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        }

        static func emitPowerState() {
            let power = SystemPowerSource.currentType.replacingOccurrences(of: " ", with: "_")
            emit("low_power_mode=\(ProcessInfo.processInfo.isLowPowerModeEnabled) power_source=\(power)")
        }

        static func emit(_ value: String) {
            FileHandle.standardOutput.write(Data("\(Date.now.ISO8601Format(.init(includingFractionalSeconds: true))) \(value)\n".utf8))
        }
    }
#endif
