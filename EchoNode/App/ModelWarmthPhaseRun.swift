#if DEBUG
    import Darwin
    import Foundation

    /// Fixed-offset demand after the shipping controller's actual refresh.
    /// No recording-start hint here: this isolates the refresh's timing effect.
    @MainActor enum ModelWarmthPhaseRun {
        static let plan: [[Int]] = [
            [2, 20, 5, 30, 10, 40, 60],
            [30, 5, 40, 10, 2, 20, 60],
            [10, 40, 20, 2, 30, 5, 60]
        ]

        enum Failure: Error { case refreshTimeout, unavailable, generation, pressure, offset, arguments }

        private struct Phase {
            let label: String
            let offset: Int
            let refreshes: Int
        }

        static func startIndex(_ arguments: [String]) throws -> Int {
            guard let raw = arguments.first(where: { $0.hasPrefix("--phase-start=") }) else { return 0 }
            guard let value = Int(raw.dropFirst("--phase-start=".count)), (0 ..< 21).contains(value) else {
                throw Failure.arguments
            }
            return value
        }

        static func retryOffsets(_ arguments: [String]) throws -> [Int]? {
            guard let raw = arguments.first(where: { $0.hasPrefix("--phase-retry=") }) else { return nil }
            let parts = raw.dropFirst("--phase-retry=".count).split(separator: ",", omittingEmptySubsequences: false)
            let values = parts.compactMap { Int($0) }
            guard values.count == parts.count, !values.isEmpty, values.count <= 21,
                  values.allSatisfy({ plan[0].contains($0) }),
                  !arguments.contains(where: { $0.hasPrefix("--phase-start=") })
            else { throw Failure.arguments }
            return values
        }

        static func refreshCount(_ arguments: [String]) throws -> Int {
            guard let raw = arguments.first(where: { $0.hasPrefix("--phase-refreshes=") }) else { return 1 }
            guard let value = Int(raw.dropFirst("--phase-refreshes=".count)), (1 ... 10).contains(value) else {
                throw Failure.arguments
            }
            return value
        }

        static func run() async throws {
            let start = try startIndex(CommandLine.arguments)
            let retry = try retryOffsets(CommandLine.arguments)
            let blocks = retry.map { [$0] } ?? plan
            let refreshes = try refreshCount(CommandLine.arguments)
            let recordingPrewarm = CommandLine.arguments.contains("--phase-recording")
            guard !recordingPrewarm || (retry != nil && blocks.flatMap(\.self).allSatisfy { $0 >= 5 && $0 < 45 }) else {
                throw Failure.arguments
            }
            let retryID = UUID().uuidString
            let model = FoundationModelsPolisher()
            guard model.isAvailable else { throw Failure.unavailable }
            let state = AppState()
            let events = RefreshEvents()
            let activity = ModelWarmthActivity(enabled: true, polisher: model, state: state, onRefresh: events.record)
            let prewarmer = DictationPrewarmer(appState: state, polisher: model, keepWarm: activity.warmer)
            prewarmer.startMonitoring()
            defer { activity.warmer.stop() }
            ModelWarmthRun
                .emit("phase_study=refresh pid=\(ProcessInfo.processInfo.processIdentifier) recording_prewarm=\(recordingPrewarm)")
            ModelWarmthRun.emit("phase_refreshes=\(refreshes)")
            ModelWarmthRun.emitPowerState()
            try await waitForResources()
            _ = try await polish(model, label: "seed", state: state)
            try await waitForResources()
            _ = try await polish(model, label: "seed_ready", state: state)
            _ = state.transition(to: .idle)
            activity.warmer.completedDictation(intensity: .standard)
            var index = 0
            for (block, offsets) in blocks.enumerated() {
                for offset in offsets {
                    defer { index += 1 }
                    guard index >= start else { continue }
                    let prefix = retry == nil ? "b\(block + 1)" : "retry_\(retryID)_\(index)"
                    try await trial(
                        Phase(label: "\(prefix)_offset_\(offset)", offset: offset, refreshes: refreshes),
                        model: model, state: state, events: events,
                        prewarmer: recordingPrewarm ? prewarmer : nil
                    )
                    _ = state.transition(to: .idle)
                    activity.warmer.completedDictation(intensity: .standard)
                }
            }
        }

        private static func trial(
            _ phase: Phase,
            model: FoundationModelsPolisher, state: AppState, events: RefreshEvents, prewarmer: DictationPrewarmer?
        ) async throws {
            let label = phase.label
            let offset = phase.offset
            ModelWarmthRun.emit("phase_wait=\(label) target_offset=\(offset)")
            for index in 1 ..< phase.refreshes {
                let event = try await events.nextWithTimeout()
                let wall = event.wall.ISO8601Format(.init(includingFractionalSeconds: true))
                ModelWarmthRun.emit("phase_conditioning=\(label) index=\(index) refresh_at=\(wall)")
            }
            let event = try await events.nextWithTimeout()
            let hintsBefore = await model.latencyRecordingPrewarmCount
            ModelWarmthRun.emit("phase_refresh=\(label) refresh_at=\(event.wall.ISO8601Format(.init(includingFractionalSeconds: true)))")
            // The 60 s observation windows suppress a second refresh and contain
            // no foreground inference until their end, so the VM fall is uncensored.
            if offset == 60 {
                _ = state.transition(to: .recording)
                _ = state.transition(to: .transcribing)
            }
            if let prewarmer {
                try await Task.sleep(until: event.clock.advanced(by: .seconds(offset - 3)), tolerance: .zero)
                _ = state.transition(to: .recording)
                ModelWarmthRun.emit("phase_recording=\(label) lead_seconds=3")
                prewarmer.beginRecording(intensity: .standard)
            }
            let target = event.clock.advanced(by: .seconds(offset))
            if ContinuousClock.now < target {
                try await Task.sleep(until: target, tolerance: .zero)
            }
            let actual = seconds(event.clock.duration(to: .now))
            let issued = await model.latencyRecordingPrewarmCount - hintsBefore
            ModelWarmthRun.emit("phase_recording_hints=\(label) issued=\(issued)")
            let normal = DictationPrewarmer.memoryPressureIsNormal()
            ModelWarmthRun.emitPowerState()
            ModelWarmthRun
                .emit("phase_demand=\(label) target_offset=\(offset) actual_offset=\(actual) pressure_normal=\(normal) load=\(load())")
            guard normal else { throw Failure.pressure }
            guard actual >= Double(offset), actual < Double(offset) + 0.5 else { throw Failure.offset }
            if state.phase == .recording {
                _ = state.transition(to: .transcribing)
            }
            let duration = try await polish(model, label: label, state: state)
            ModelWarmthRun.emit("phase_result=\(label) target_offset=\(offset) actual_offset=\(actual) seconds=\(duration)")
            try await waitForResources()
            // Normalize the model's last demand use before the next 45 s idle.
            // Waiting for host eligibility must not silently lengthen that age.
            _ = try await polish(model, label: "reset_\(label)", state: state)
        }

        private static func polish(_ model: FoundationModelsPolisher, label: String, state: AppState) async throws -> Double {
            if state.phase == .idle {
                _ = state.transition(to: .recording)
                _ = state.transition(to: .transcribing)
            }
            let before = await model.latencyResponseCount
            let start = ContinuousClock.now
            let text = await model.polish(ModelWarmthRun.fixture, context: nil, configuration: .init(
                intensity: .standard, tone: .keepMyWords, languageHint: .init(text: "English", isCertain: true), standingInstruction: ""
            ))
            let duration = seconds(start.duration(to: .now))
            guard !text.isEmpty, await model.latencyResponseCount == before + 1 else { throw Failure.generation }
            ModelWarmthRun.emit("phase_response=\(label) seconds=\(duration) chars=\(text.count)")
            return duration
        }

        private static func waitForResources() async throws {
            while true {
                let loads = load()
                let normal = DictationPrewarmer.memoryPressureIsNormal()
                ModelWarmthRun.emit("phase_eligibility load=\(loads) pressure_normal=\(normal)")
                if loads[0] < 3, normal {
                    return
                }
                try await Task.sleep(for: .seconds(30), tolerance: .seconds(3))
            }
        }

        private static func load() -> [Double] {
            var values = [Double](repeating: 0, count: 3)
            _ = values.withUnsafeMutableBufferPointer { getloadavg($0.baseAddress, 3) }
            return values
        }

        private static func seconds(_ duration: Duration) -> Double {
            let value = duration.components
            return Double(value.seconds) + Double(value.attoseconds) / 1e18
        }

        private final class RefreshEvents {
            struct Event {
                let clock: ContinuousClock.Instant
                let wall: Date
            }

            private var buffered: Event?
            private var waiting: CheckedContinuation<Event, any Error>?
            func nextWithTimeout() async throws -> Event {
                let timeout = Task {
                    try? await Task.sleep(for: .seconds(90), tolerance: .seconds(3))
                    if !Task.isCancelled {
                        fail()
                    }
                }
                defer { timeout.cancel() }
                return try await next()
            }

            func record(_ clock: ContinuousClock.Instant, _ wall: Date) {
                let event = Event(clock: clock, wall: wall)
                if let waiting {
                    self.waiting = nil
                    waiting.resume(returning: event)
                } else {
                    buffered = event
                }
            }

            func next() async throws -> Event {
                if let buffered {
                    self.buffered = nil
                    return buffered
                }
                return try await withCheckedThrowingContinuation { waiting = $0 }
            }

            func fail() {
                waiting?.resume(throwing: Failure.refreshTimeout)
                waiting = nil
            }
        }
    }
#endif
