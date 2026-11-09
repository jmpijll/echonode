#if DEBUG
    import Foundation

    extension LatencyRun {
        struct Configuration {
            let engine: TranscriptionEngineKind
            let input: URL
            let polish: Bool
            let reload: Bool
            let idleSeconds: Double
            let recordingSeconds: Double
            let prewarmModel: Bool
            let preloadVAD: Bool
            let recordingWork: Bool
            let ownerSettings: Bool
            let repetitions: Int

            static func parse(_ arguments: [String], bundleID: String?) throws -> Self {
                guard let bundleID, bundleID != "com.jmpijll.EchoNode" else { throw Failure.isolation }
                guard let flag = arguments.firstIndex(of: LatencyRun.argument), arguments.count > flag + 2,
                      let engine = TranscriptionEngineKind(rawValue: arguments[flag + 1])
                else { throw Failure.arguments }
                let idleArgument = arguments.first(where: { $0.hasPrefix("--idle-seconds=") })
                let idleSeconds = try idleArgument.map { argument in
                    guard let value = Double(argument.dropFirst("--idle-seconds=".count)),
                          value.isFinite, value >= 0, value <= 1800 else { throw Failure.arguments }
                    return value
                } ?? 0
                let recordingArgument = arguments.first(where: { $0.hasPrefix("--recording-seconds=") })
                let recordingSeconds = try recordingArgument.map { argument in
                    guard let value = Double(argument.dropFirst("--recording-seconds=".count)),
                          value.isFinite, value >= 0, value <= 60 else { throw Failure.arguments }
                    return value
                } ?? (arguments.contains("--prewarm-model") ? 3 : 0)
                let repetitionsArgument = arguments.first(where: { $0.hasPrefix("--repetitions=") })
                let repetitions = try repetitionsArgument.map { argument in
                    guard let value = Int(argument.dropFirst("--repetitions=".count)), (1 ... 20).contains(value)
                    else { throw Failure.arguments }
                    return value
                } ?? 6
                return Self(
                    engine: engine, input: URL(fileURLWithPath: arguments[flag + 2]),
                    polish: arguments.contains("--polish"), reload: arguments.contains("--reload"),
                    idleSeconds: idleSeconds, recordingSeconds: recordingSeconds,
                    prewarmModel: arguments.contains("--prewarm-model"),
                    preloadVAD: arguments.contains("--preload-vad"),
                    recordingWork: arguments.contains("--recording-work"),
                    ownerSettings: arguments.contains("--owner-settings"), repetitions: repetitions
                )
            }
        }
    }
#endif
