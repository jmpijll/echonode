#if DEBUG
    import AppKit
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

            static func parse(_ arguments: [String], bundleID: String?) throws -> Self {
                guard let bundleID, bundleID != "com.jmpijll.EchoNode" else { throw Failure.isolation }
                guard let flag = arguments.firstIndex(of: LatencyRun.argument), arguments.count > flag + 2,
                      let engine = TranscriptionEngineKind(rawValue: arguments[flag + 1])
                else { throw Failure.arguments }
                return Self(
                    engine: engine, input: URL(fileURLWithPath: arguments[flag + 2]),
                    polish: arguments.contains("--polish"), reload: arguments.contains("--reload")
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
            emit("schema=1")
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
            settings.dictationLanguage = DictationLanguage(isoCode: "en")
            settings.cleanupIntensity = configuration.polish ? .standard : .off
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
            for index in 0 ..< 6 {
                try await measurePipeline(configuration, graph: graph, samples: samples, index: index)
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
            let settings = graph.settings
            let streaming = graph.streaming
            let builder = graph.builder
            let platform = graph.platform
            let insertion = graph.insertion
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
            emit("pipeline_\(index == 0 ? "first" : "warm")_seconds=\(total)")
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
            let enhancer = DictationEnhancer(
                dictionary: DictionaryStore(context: context), snippets: SnippetStore(context: context),
                appCategories: AppCategoryStore(context: context), settings: settings,
                polisher: FoundationModelsPolisher(), translator: DictationTranslator()
            )
            let builder = DictationOutcomeBuilder(
                settings: settings, vad: SileroVoiceActivityDetector(cachedModelURL: vadPath), modelManager: manager,
                appOverrides: AppOverrideStore(context: context), enhancer: enhancer, streamingController: streaming,
                vocabulary: VocabularyStore(context: context), vocabularyBoosting: VocabularyBoostingModel()
            )
            let platform = LatencyInsertionPlatform()
            return Graph(
                settings: settings, manager: manager, streaming: streaming, builder: builder, container: container,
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

        private static func emit(_ text: String) {
            FileHandle.standardOutput.write(Data((text + "\n").utf8))
        }
    }
#endif
