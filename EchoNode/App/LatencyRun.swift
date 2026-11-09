#if DEBUG
    import AppKit
    import Darwin
    import Dispatch
    import FluidAudio
    import FoundationModels
    import SwiftData

    /// File-fed pipeline measurements. This entry point never constructs the
    /// live composition root, capture service, permissions service or history.
    @MainActor enum LatencyRun {
        static let argument = "-EchoNodeLatency"

        struct Configuration {
            let engine: TranscriptionEngineKind
            let input: URL
            let polish: Bool
            let reload: Bool
            let idleSeconds: Double
            let recordingSeconds: Double
            let prewarmModel: Bool
            let preloadVAD: Bool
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
                    ownerSettings: arguments.contains("--owner-settings"), repetitions: repetitions
                )
            }
        }

        enum Failure: Error {
            case isolation, arguments, modelMissing, preparation, noTranscript, insertion, polishUnavailable
        }

        static func main() -> Never {
            AppLogger.minimumLevel = .warning
            Task {
                do {
                    let configuration = try Configuration.parse(CommandLine.arguments, bundleID: Bundle.main.bundleIdentifier)
                    try await run(configuration)
                    exit(0)
                } catch {
                    Log.app.error("Latency probe failed: \(String(describing: error), privacy: .public)")
                    FileHandle.standardError.write(Data("Latency probe failed: \(error)\n".utf8))
                    exit(2)
                }
            }
            dispatchMain()
        }

        private struct Graph {
            let vad: SileroVoiceActivityDetector
            let prewarmer: DictationPrewarmer
            let polisher: FoundationModelsPolisher
            let settings: SettingsStore
            let manager: ModelManager
            let streaming: StreamingDictationController
            let builder: DictationOutcomeBuilder
            let container: ModelContainer
            let platform: LatencyInsertionPlatform
            let insertion: InsertionService
        }

        private static func run(_ configuration: Configuration) async throws {
            let startupStart = ContinuousClock.now
            emit("schema=3")
            emit("probe_started_at=\(Date.now.ISO8601Format())")
            emit("localized_engine_summary=\(configuration.engine.summary)")
            emit("localized_language_advice=\(configuration.engine.languageAdvice(for: .auto))")
            emit("localized_fallback_advice=\(configuration.engine.languageAdvice(for: .init(isoCode: "be")))")
            let suite = "EchoNodeLatency.\(UUID().uuidString)"
            guard let defaults = UserDefaults(suiteName: suite) else { throw Failure.isolation }
            defer { defaults.removePersistentDomain(forName: suite) }
            if configuration.polish, SystemLanguageModel.default.availability != .available {
                throw Failure.polishUnavailable
            }
            let settings = SettingsStore(defaults: defaults)
            settings.transcriptionEngine = configuration.engine
            settings.dictationLanguage = configuration.ownerSettings ? .auto : DictationLanguage(isoCode: "en")
            settings.cleanupIntensity = configuration.polish ? (configuration.ownerSettings ? .light : .standard) : .off
            settings.setTone(.keepMyWords, for: .other)
            settings.vocabularyBoostingEnabled = false
            settings.crossLanguageTranslationEnabled = false
            let graph = try await makeGraph(configuration, settings: settings)
            let manager = graph.manager
            let samples = try await AudioFileDecoder.decode(fileURL: configuration.input).samples
            emit("engine=\(configuration.engine.rawValue) audio_seconds=\(Double(samples.count) / 16000) polish=\(configuration.polish)")
            let loadStart = ContinuousClock.now
            guard await manager.prepare(configuration.engine) else { throw Failure.preparation }
            emit("prepare_seconds=\(seconds(since: loadStart))")
            emit("probe_start_to_ready_seconds=\(seconds(since: startupStart))")
            emitFootprint("ready")
            if configuration.preloadVAD {
                let start = ContinuousClock.now
                try await graph.vad.prepare(whisperMode: false)
                emit("vad_preload_seconds=\(seconds(since: start))")
                emitFootprint("vad_preloaded")
            }
            for index in 0 ..< configuration.repetitions {
                try await measurePipeline(configuration, graph: graph, samples: samples, index: index)
            }
            if configuration.idleSeconds > 0 {
                emit("idle_begin_seconds=\(configuration.idleSeconds) at=\(Date.now.ISO8601Format())")
                let idleStart = ContinuousClock.now
                try await Task.sleep(for: .seconds(configuration.idleSeconds), tolerance: .zero)
                emit("idle_elapsed_seconds=\(seconds(since: idleStart)) at=\(Date.now.ISO8601Format())")
                emitFootprint("after_idle")
                try await measurePipeline(configuration, graph: graph, samples: samples, index: -1)
                for index in 1 ..< configuration.repetitions {
                    try await measurePipeline(configuration, graph: graph, samples: samples, index: index)
                }
            }
            if configuration.reload, configuration.engine != .appleSpeech {
                settings.transcriptionEngine = .appleSpeech
                await manager.requestInactiveEngineUnload()
                settings.transcriptionEngine = configuration.engine
                let start = ContinuousClock.now
                guard await manager.prepare(configuration.engine) else { throw Failure.preparation }
                emit("reload_after_switch_seconds=\(seconds(since: start))")
            }
        }

        private static func measurePipeline(_ configuration: Configuration, graph: Graph, samples: [Float], index: Int) async throws {
            let phase = index < 0 ? "idle" : index == 0 ? "first" : "warm"
            emit("pipeline_started_at=\(Date.now.ISO8601Format()) phase=\(phase)")
            let settings = graph.settings
            let streaming = graph.streaming
            let builder = graph.builder
            let platform = graph.platform
            let insertion = graph.insertion
            let leadStart = ContinuousClock.now
            if configuration.prewarmModel {
                emit("memory_allows_prewarm=\(DictationPrewarmer.memoryPressureIsNormal())")
                graph.prewarmer.beginRecording(intensity: settings.cleanupIntensity)
            }
            if configuration.recordingSeconds > 0 {
                try await Task.sleep(for: .seconds(configuration.recordingSeconds), tolerance: .zero)
                emit("recording_lead_seconds=\(seconds(since: leadStart))")
                emitFootprint("before_release_\(phase)")
            }
            if configuration.engine.isStreaming {
                let sink = try await streaming.begin(
                    language: settings.dictationLanguage, terms: [], includeWordConfidence: false, using: configuration.engine
                )
                for offset in stride(from: 0, to: samples.count, by: 1360) {
                    sink(Array(samples[offset ..< min(samples.count, offset + 1360)]))
                }
            }
            LatencySignposts.startRecording()
            let start = ContinuousClock.now
            let callsBefore = await graph.polisher.latencyRequestCount
            let outcome: CaptureOutcome = if configuration.engine.isStreaming {
                await builder.streamingOutcome(
                    samples: samples, language: settings.dictationLanguage, engine: configuration.engine, destination: .none
                ).outcome
            } else {
                await builder.transcribeOutcome(from: samples, to: .none).outcome
            }
            guard case let .transcribed(capture) = outcome, !capture.transcript.isEmpty else { throw Failure.noTranscript }
            let interval = LatencySignposts.begin(.insertion)
            let delivered = await insertion.deliver(
                capture.transcript, pressReturn: false, targeting: platform.frontmostBundleID, element: platform.element
            )
            LatencySignposts.end(.insertion, interval)
            guard delivered.succeeded else { throw Failure.insertion }
            let total = seconds(since: start)
            let intervals = LatencySignposts.finishRecording()
            emit("pipeline_\(phase)_seconds=\(total)")
            await emit("polish_requests=\(graph.polisher.latencyRequestCount - callsBefore)")
            emit("raw_transcript=\(capture.rawTranscript)")
            emit("delivered_transcript=\(capture.transcript)")
            emit("pipeline_finished_at=\(Date.now.ISO8601Format())")
            emitFootprint("after_pipeline")
            for interval in intervals {
                emit("stage=\(interval.name) seconds=\(interval.seconds)")
            }
        }

        private static func makeGraph(_ configuration: Configuration, settings: SettingsStore) async throws -> Graph {
            let container = AppDependencies.makeModelContainer(inMemory: true)
            let context = container.mainContext
            let files = try modelFiles()
            let parakeet = ParakeetTranscriptionEngine(cachedModelsDirectory: files.directory
                .appendingPathComponent(Repo.parakeetV3.folderName))
            let ultra = ParakeetTranscriptionEngine(
                model: .ultra,
                cachedModelsDirectory: files.directory.appendingPathComponent(Repo.parakeetUltra.folderName)
            )
            let whisper = try makeWhisperEngine(configuration)
            let nemotron = NemotronStreamingEngine(cachedModelsDirectory: files.directory
                .appending(path: Repo.nemotronUnified.folderName))
            let apple = AppleSpeechTranscriptionEngine(installAssets: false)
            let engines: [TranscriptionEngineKind: any TranscriptionEngine] = [
                .parakeet: parakeet, .parakeetUltra: ultra, .whisper: whisper, .nemotronStreaming: nemotron, .appleSpeech: apple
            ]
            if configuration.engine != .appleSpeech {
                guard await engines[configuration.engine]?.hasModelFilesOnDisk == true else { throw Failure.modelMissing }
            }
            let vadPath = try files.require("silero-vad/" + ModelNames.VAD.sileroVadFile)
            let manager = ModelManager(
                settings: settings, parakeet: parakeet, parakeetUltra: ultra, whisper: whisper,
                nemotronStreaming: nemotron, appleSpeech: apple, isIdle: { true }
            )
            let appState = AppState()
            let streaming = StreamingDictationController(
                engines: [.appleSpeech: AppleSpeechStreamingTranscriptionEngine(installAssets: false), .nemotronStreaming: nemotron],
                appState: appState, prepare: { await manager.prepare($0) }
            )
            let vad = SileroVoiceActivityDetector(cachedModelURL: vadPath)
            let polisher = FoundationModelsPolisher()
            let prewarmer = DictationPrewarmer(appState: appState, polisher: polisher)
            prewarmer.startMonitoring()
            let enhancer = DictationEnhancer(
                dictionary: DictionaryStore(context: context), snippets: SnippetStore(context: context),
                appCategories: AppCategoryStore(context: context), settings: settings,
                polisher: polisher, translator: DictationTranslator()
            )
            let builder = DictationOutcomeBuilder(
                settings: settings, vad: vad, modelManager: manager,
                appOverrides: AppOverrideStore(context: context), enhancer: enhancer, streamingController: streaming,
                vocabulary: VocabularyStore(context: context), vocabularyBoosting: VocabularyBoostingModel()
            )
            let platform = LatencyInsertionPlatform()
            return Graph(
                vad: vad, prewarmer: prewarmer, polisher: polisher, settings: settings, manager: manager, streaming: streaming,
                builder: builder,
                container: container,
                platform: platform, insertion: InsertionService(platform: platform)
            )
        }

        static func modelFiles(
            path: String? = ProcessInfo.processInfo.environment["ECHONODE_VALIDATION_MODELS_DIRECTORY"],
            realModelsDirectory: URL = ModelStorage.appSupportDirectory.appending(path: "Models")
        ) throws -> LatencyModelFiles {
            try LatencyModelFiles(path: path, realModelsDirectory: realModelsDirectory)
        }

        private static func makeWhisperEngine(_ configuration: Configuration) throws -> WhisperKitTranscriptionEngine {
            let directory = try modelFiles().directory
            let tokenizer = WhisperTokenizerStorage(modelsDirectory: directory)
            if configuration.engine == .whisper, !tokenizer.isComplete {
                throw Failure.modelMissing
            }
            return WhisperKitTranscriptionEngine(
                modelsDirectory: directory,
                prepareTokenizer: { _ in
                    guard tokenizer.isComplete else { throw Failure.modelMissing }
                },
                legacyTokenizerDirectory: nil
            )
        }

        private static func seconds(since start: ContinuousClock.Instant) -> Double {
            let duration = start.duration(to: .now).components
            return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        }

        private static func emitFootprint(_ phase: String) {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            if result == KERN_SUCCESS {
                emit("footprint_phase=\(phase) bytes=\(info.phys_footprint)")
            }
        }

        private static func emit(_ text: String) {
            FileHandle.standardOutput.write(Data((text + "\n").utf8))
        }
    }
#endif
