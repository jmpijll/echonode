import FluidAudio
import Foundation
import WhisperKit

// The standing ValidationHarness modes. Shared engine loading, real per-engine
// runners and the audio helpers live in their own HarnessCore files; the
// historical M44 gauntlet moved to the research executable (ValidationHarnessResearch),
// like the other parked spikes, so this binary only carries standing modes.
//
// Run from this directory: `swift run -c release ValidationHarness <mode>`

public func runValidationHarness() async throws {
    // Line-buffer stdout even when redirected to a log file, so long
    // background runs show live progress instead of block-buffered
    // silence (observed: an hour-long bench with an empty log).
    setvbuf(stdout, nil, _IOLBF, 0)
    let args = Array(CommandLine.arguments.dropFirst())
    switch args.first {
    case "apple-phrases":
        try await runApplePhrasesProbe()
    case "fetch-fleurs":
        try await Fleurs.fetch(languages: ["en", "nl", "de", "fr", "es"])
        print("FLEURS fetch complete.")
    case "voicelock":
        try await runVoiceLockSpike()
    case "voicelock-fleurs":
        var samplePerLanguage = 20
        if let index = args.firstIndex(of: "--sample"), index + 1 < args.count, let value = Int(args[index + 1]) {
            samplePerLanguage = value
        }
        try await runVoiceLockFleursSpike(samplePerLanguage: samplePerLanguage)
    case "voicelock-silence":
        var samplePerLanguage = 15
        if let index = args.firstIndex(of: "--sample"), index + 1 < args.count, let value = Int(args[index + 1]) {
            samplePerLanguage = value
        }
        try await runVoiceLockSilenceSpike(samplePerLanguage: samplePerLanguage)
    case "m44", "ensemble", "ambient-vocab":
        print(
            "`\(args[0])` moved with the other historical research to the separate executable — "
                + "run `swift run -c release ValidationHarnessResearch \(args[0])`."
        )
        exit(64)
    case "whisper-tokenizer":
        try await prepareHarnessWhisperTokenizer(in: whisperModelsRoot)
    case "whisper-offline":
        try await runWhisperOfflineCheck(cpuOnly: args.contains("--cpu-only"))
    case "whisper-prompt-matrix":
        try await runWhisperPromptMatrix(wordTimestamps: args.contains("--word-timestamps"))
    case "whisper-prompt-debug":
        // Standalone repro for a real bug found while building the M52
        // ambient-vocab spike: `WhisperKitTranscriptionEngine.
        // transcribe()`'s `options.promptTokens` (M22's Whisper
        // vocabulary-boosting mechanism) makes `pipe.transcribe` return
        // an EMPTY transcript — no thrown error, `noSpeechProb` still
        // 0.0 — for every non-empty term list tried, including the
        // app's own `sharedVocabularyTerms` reproduced here byte-by-
        // byte. `wordTimestamps` is not the cause (tried both). Confirms
        // this is a standing bug in shipped M22 functionality, not
        // something new the M52 corpus introduced — silently drops the
        // whole dictation for anyone using Whisper + saved vocabulary
        // terms together (`DictationCoordinator.swift`'s insertion gate
        // skips on an empty transcript). Left in as a fast repro for
        // whoever picks up the fix.
        let pipe = try await loadWhisper()
        print("Whisper loaded")
        let samples = try synthesize(
            text: "I'm testing whether EchoNode's FluidAudio engine can run inside a Kubernetes cluster using CoreML for inference.",
            voice: "Samantha", trailingSilenceSeconds: 0.3
        )
        for terms in [[], sharedVocabularyTerms] {
            var options = DecodingOptions(language: "en", detectLanguage: false)
            if !terms.isEmpty, let tokenizer = pipe.tokenizer {
                let promptText = terms.joined(separator: ", ")
                let encoded = tokenizer.encode(text: " " + promptText)
                let filtered = encoded.filter { $0 < tokenizer.specialTokens.specialTokenBegin }
                print("  promptText='\(promptText)' filtered=\(filtered)")
                options.promptTokens = filtered
            }
            let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
            for (i, r) in results.enumerated() {
                print("  segment[\(i)] text='\(r.text)' noSpeechProb=\(r.segments.map(\.noSpeechProb))")
            }
        }
    case "bench":
        var options = BenchOptions()
        if args.contains("--smoke") {
            options.smoke = true
        }
        if args.contains("--write-baseline") {
            options.writeBaseline = true
        }
        if args.contains("--no-fleurs") {
            options.includeFleurs = false
        }
        if args.contains("--no-sensevoice") {
            options.includeSenseVoice = false
        }
        if args.contains("--exhaustive-fleurs") {
            options.fleursSamplePerLanguage = nil
        }
        if let index = args.firstIndex(of: "--fleurs-sample"), index + 1 < args.count {
            options.fleursSamplePerLanguage = Int(args[index + 1])
        }
        try await runBench(options: options)
    case "cohere-native":
        // Verification spike for FluidAudio's own first-party Cohere
        // Transcribe pipeline (v0.15.5 — the exact version this app
        // ships), discovered while investigating the M47 Cohere-adapter
        // follow-up. Downloads FluidInference/cohere-transcribe-03-2026-
        // coreml/q8 (pre-compiled, first-party — NOT the third-party
        // conversion the earlier from-scratch spike used) and runs it
        // against real audio via CoherePipeline.transcribeLong.
        let baseDir = appSupportDir.appending(path: "Models", directoryHint: .isDirectory)
        print("Downloading FluidInference/cohere-transcribe-03-2026-coreml/q8 (this may take a while for the ~1GB encoder)...")
        try await ModelHub.download(.cohereTranscribeCoreml, to: baseDir) { progress in
            // Deliberately no per-callback print here — progress resets
            // per-file, so logging every callback floods the log with
            // "0%" at the start of each new file. A start/whole-download
            // completion message is enough for this diagnostic.
            _ = progress
        }
        print("Download complete.")
        let modelsDir = baseDir.appendingPathComponent(Repo.cohereTranscribeCoreml.folderName)
        print("Loading models from \(modelsDir.path)...")
        // .cpuAndGPU, not .cpuAndNeuralEngine: ANE compilation of this
        // model needs several GB of scratch space under
        // ~/Library/Caches/.../com.apple.e5rt.e5bundlecache (hit a real
        // disk-full here with 7GB free) — the same class of ANE
        // cold-compile cost the third-party conversion's own benchmark
        // JSON documented. Revisit ANE vs GPU as a real compute-unit
        // decision once transcript quality itself is verified.
        let cohereModels = try await CoherePipeline.loadModels(
            encoderDir: modelsDir, decoderDir: modelsDir, vocabDir: modelsDir, computeUnits: .cpuAndGPU
        )
        print("Loaded. decoderVariant=\(cohereModels.decoderVariant)")
        let cpipeline = CoherePipeline()

        let testSet: [(String, String, CohereAsrConfig.Language)] = [
            ("The quick brown fox jumps over the lazy dog near the riverbank this morning.", "Samantha", .english),
            ("Dit is een echte test van de nieuwe spraakherkenning in het Nederlands.", "Xander", .dutch),
            ("Dies ist ein kurzer deutscher Testsatz für automatische Spracherkennung.", "Anna", .german)
        ]
        for (text, voice, language) in testSet {
            let samples = try synthesize(text: text, voice: voice, trailingSilenceSeconds: 0)
            let start = Date()
            let result = try await cpipeline.transcribe(audio: samples, models: cohereModels, language: language)
            print("[\(language)] (\(Date().timeIntervalSince(start))s): \(result.text)")
        }

        // Long-form: exercise transcribeLong's >35s chunking + merge path
        // for real (the earlier en-multi-1 test was only ~13s — pass-
        // through, never touching the chunk/merge code at all). Reuse
        // the M46 harness's cached ~60s long-form clips.
        for (id, voice, language) in [("lf-en-1", "Samantha", CohereAsrConfig.Language.english), ("lf-nl-1", "Xander", .dutch)] {
            let path = FileManager.default.currentDirectoryPath + "/.corpus/synth/\(id.replacingOccurrences(of: "-", with: "_"))__\(voice).wav"
            guard FileManager.default.fileExists(atPath: path) else {
                print("\n(\(id) not cached — run the main bench corpus first to generate it)")
                continue
            }
            let longSamples = try loadSamples(from: URL(fileURLWithPath: path))
            print(
                "\nLong-form chunking test: \(id), \(Double(longSamples.count) / sampleRate)s audio (>35s exercises real chunk+merge)"
            )
            let start = Date()
            let longResult = try await cpipeline.transcribeLong(audio: longSamples, models: cohereModels, language: language)
            print("transcribeLong (\(Date().timeIntervalSince(start))s): \(longResult.text)")
        }

        // Real accuracy check for this specific q8 FluidAudio-hosted
        // variant (distinct precision from the earlier 4-bit third-party
        // adapter) — 10 real FLEURS clips per language.
        let manifestPath = FileManager.default.currentDirectoryPath + "/bench-manifest.json"
        if FileManager.default.fileExists(atPath: manifestPath) {
            struct MItem: Decodable { let id: String
                let audio: String
                let language: String
                let source: String
                let reference: String
            }
            let items = try JSONDecoder().decode([MItem].self, from: Data(contentsOf: URL(fileURLWithPath: manifestPath)))
            var byLang: [String: [MItem]] = [:]
            for item in items where item.source == "fleurs" {
                byLang[item.language, default: []].append(item)
            }
            let langMap: [String: CohereAsrConfig.Language] = [
                "en": .english,
                "nl": .dutch,
                "de": .german,
                "fr": .french,
                "es": .spanish
            ]
            print("\n=== Cohere (FluidAudio q8) — FLEURS WER ===")
            for (code, cLang) in langMap.sorted(by: { $0.key < $1.key }) {
                guard let clips = byLang[code]?.prefix(10) else { continue }
                var totalWER = 0.0
                var count = 0
                for clip in clips {
                    let samples = try loadSamples(from: URL(fileURLWithPath: clip.audio))
                    let result = try await cpipeline.transcribe(audio: samples, models: cohereModels, language: cLang)
                    totalWER += WER.compute(reference: clip.reference, hypothesis: result.text)
                    count += 1
                }
                print("\(code): \(String(format: "%.1f%%", totalWER / Double(count) * 100)) (n=\(count))")
            }
        }
    case "whisper-variant":
        // M47 candidate column: run the full manifest through an
        // arbitrary WhisperKit model variant (e.g. "large-v3" to answer
        // "is the shipped turbo costing accuracy?"). Same record shape;
        // report lands in whisper-<variant>-report.json.
        guard args.count >= 2 else {
            print("Usage: ValidationHarness whisper-variant <variant>")
            exit(1)
        }
        let variant = args[1]
        let manifest2URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("bench-manifest.json")
        struct MItem2: Codable {
            let id: String
            let audio: String
            let language: String
            let profile: String
            let source: String
            let category: String?
            let reference: String
        }
        let items2 = try JSONDecoder().decode([MItem2].self, from: Data(contentsOf: manifest2URL))
        print("Whisper variant column [\(variant)] — \(items2.count) items")
        let modelsRoot = appSupportDir.appending(path: "Models", directoryHint: .isDirectory)
        let folder = try await WhisperKit.download(variant: variant, downloadBase: modelsRoot) { _ in }
        try await prepareHarnessWhisperTokenizer(in: modelsRoot)
        let pipe = try await WhisperKit(harnessWhisperConfiguration(modelFolder: folder, modelsRoot: modelsRoot))
        print("Model ready.")
        var variantRecords: [BenchRecord] = []
        for (index, item) in items2.enumerated() {
            if index % 25 == 0 {
                print("[\(index + 1)/\(items2.count)] \(item.id)")
            }
            let samples = try loadSamples(from: URL(fileURLWithPath: item.audio))
            let run = await runWhisper(pipe: pipe, samples: samples, language: item.language, terms: [])
            variantRecords.append(BenchRecord(
                engine: "Whisper-\(variant)*", id: item.id, language: item.language, profile: item.profile,
                source: item.source, category: item.category ?? "unknown",
                wer: run.error == nil ? WER.compute(reference: item.reference, hypothesis: run.transcript) : 1.0,
                elapsedSeconds: run.elapsedSeconds, transcript: run.transcript, error: run.error
            ))
        }
        var variantSums: [String: (Double, Int)] = [:]
        for r in variantRecords where r.error == nil {
            let key = "\(r.engine)|\(r.language)|\(r.profile)"
            let entry = variantSums[key] ?? (0, 0)
            variantSums[key] = (entry.0 + r.wer, entry.1 + 1)
        }
        print("\n| Engine | Language | Profile | Mean WER |\n| --- | --- | --- | --- |")
        for (key, value) in variantSums.sorted(by: { $0.key < $1.key }) {
            let parts = key.split(separator: "|")
            print("| \(parts[0]) | \(parts[1]) | \(parts[2]) | \(String(format: "%.1f%%", value.0 / Double(value.1) * 100)) |")
        }
        printCategoryTable(variantRecords)
        let variantEncoder = JSONEncoder()
        variantEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try variantEncoder.encode(variantRecords).write(
            to: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("whisper-\(variant)-report.json")
        )
        print("Report written to whisper-\(variant)-report.json")
    case "sensevoice":
        // Standalone retry for the SenseVoice column (its model download
        // stalled behind HF rate-limiting during the first full bench).
        // English items only — the model is zh/en/ja/ko/yue.
        let manifestURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("bench-manifest.json")
        struct MItem: Codable {
            let id: String
            let audio: String
            let language: String
            let profile: String
            let source: String
            let category: String?
            let reference: String
        }
        let items = try JSONDecoder().decode([MItem].self, from: Data(contentsOf: manifestURL))
            .filter { $0.language == "en" }
        print("SenseVoice column — \(items.count) English items")
        let sense = try await loadSenseVoice()
        print("Model ready.")
        var records: [BenchRecord] = []
        for (index, item) in items.enumerated() {
            if index % 25 == 0 {
                print("[\(index + 1)/\(items.count)] \(item.id)")
            }
            let samples = try loadSamples(from: URL(fileURLWithPath: item.audio))
            let (text, elapsed, error) = await runSenseVoice(manager: sense, samples: samples)
            records.append(BenchRecord(
                engine: "SenseVoice*", id: item.id, language: item.language, profile: item.profile,
                source: item.source, category: item.category ?? "unknown",
                wer: error == nil ? WER.compute(reference: item.reference, hypothesis: text) : 1.0,
                elapsedSeconds: elapsed, transcript: text, error: error
            ))
        }
        var sums: [String: (Double, Int)] = [:]
        for r in records where r.error == nil {
            let key = "\(r.engine)|\(r.language)|\(r.profile)"
            let entry = sums[key] ?? (0, 0)
            sums[key] = (entry.0 + r.wer, entry.1 + 1)
        }
        print("\n| Engine | Language | Profile | Mean WER |\n| --- | --- | --- | --- |")
        for (key, value) in sums.sorted(by: { $0.key < $1.key }) {
            let parts = key.split(separator: "|")
            print("| \(parts[0]) | \(parts[1]) | \(parts[2]) | \(String(format: "%.1f%%", value.0 / Double(value.1) * 100)) |")
        }
        printCategoryTable(records)
        let senseEncoder = JSONEncoder()
        senseEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try senseEncoder.encode(records).write(
            to: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("sensevoice-report.json")
        )
        print("Report written to sensevoice-report.json")
    case "nemotron-vocabulary":
        try await runUnifiedVocabularyCheck()
    case "export-manifest":
        // Writes the bench task list (absolute audio paths + references)
        // for external candidate-model columns (e.g. Tools/ModelWatch) to
        // consume — same items, same references, so WER merges honestly.
        var options = BenchOptions()
        options.regressionOnly = args.contains("--regression")
        if let index = args.firstIndex(of: "--fleurs-sample"), index + 1 < args.count {
            options.fleursSamplePerLanguage = Int(args[index + 1])
        }
        let tasks = try buildBenchTasks(options: options)
        struct ManifestItem: Codable {
            let id: String
            let audio: String
            let language: String
            let profile: String
            let source: String
            let category: String
            let reference: String
        }
        let items = tasks.map {
            ManifestItem(
                id: $0.id, audio: $0.audioURL.path, language: $0.language,
                profile: $0.profile, source: $0.source, category: $0.category, reference: $0.reference
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("bench-manifest.json")
        try encoder.encode(items).write(to: url)
        print("Manifest written: \(items.count) items → bench-manifest.json")
    case "parakeet-audition":
        try await ParakeetAudition.run(arguments: Array(args.dropFirst()))
    case "parakeet-audition-report":
        try ParakeetAudition.report(arguments: Array(args.dropFirst()))
    case "longform":
        try await LongForm.run(arguments: Array(args.dropFirst()))
    case "longform-report":
        try LongForm.report(arguments: Array(args.dropFirst()))
    case "streaming-startup-latency":
        try await runStreamingStartupLatency(arguments: Array(args.dropFirst()))
    case "latency":
        try await runLatency(arguments: Array(args.dropFirst()))
    case "release-boundaries":
        try await runReleaseBoundaryReplay(arguments: Array(args.dropFirst()))
    case "regression":
        var options = BenchOptions()
        options.regressionOnly = true
        options.includeFleurs = false
        options.includeMultiVoice = false
        options.includeDegraded = false
        options.includeSenseVoice = false
        try await runBench(options: options)
    default:
        print("""
        ValidationHarness — EchoNode's standing engine gauntlet and WER benchmark

        Usage: swift run -c release ValidationHarness <mode>
          fetch-fleurs           Download the FLEURS real-speech corpus (5 languages, ~1.2GB, one-time)
          bench                  Full WER benchmark: engines × languages × profiles
            --smoke              Tiny subset (2 clean items/language, no extras) to validate the pipeline
            --write-baseline     Persist this run's aggregates as baseline.json
            --fleurs-sample N    FLEURS clips per language (default 60)
            --exhaustive-fleurs  Use every downloaded FLEURS clip
            --no-fleurs / --no-sensevoice
          latency <engine> <audio>  One engine per process; one first and five warm inferences
          streaming-startup-latency <apple|nemotron>  Session setup without a microphone
          regression             Pre-tag gate: clean subset vs baseline.json; exits 2 on missing baseline,
                                 missing cells, skipped/errored items, or any WER regression
          parakeet-audition <v3|ultra>   Candidate audition: WER, latency and memory for one Parakeet
                                         version over synthetic + all FLEURS clips (one process per version)
            --tag NAME / --fleurs-sample N
          parakeet-audition-report A B   Paired comparison (95% bootstrap CI) of two audition reports (--strip-unk re-scores B without <unk>)
          longform <v3|ultra>    Long-dictation check: 1–3 minute recordings joined from FLEURS clips, through the
                                 app's long-form path (one process per version)
            --tag NAME / --per-language N
          longform-report A B    Long-form WER with paired 95% CIs, window damage, <unk>, latency, memory (--strip-unk as above)
          voicelock              M51 spike: enroll a voice, measure false-accept/false-reject vs the multi-voice matrix
          voicelock-fleurs       M51 follow-up: same question against real FLEURS speech (split-half genuine, cross-clip impostor)
            --sample N           FLEURS clips per language (default 20)
          voicelock-silence      M60 spike: pad FLEURS clips with leading/trailing silence, measure embedding distortion
            --sample N           FLEURS clips per language (default 15)
          whisper-prompt-debug   Repro for the M52-found Whisper promptTokens bug (empty transcript whenever terms is non-empty)
          whisper-prompt-matrix  Whisper vocabulary-prompt shapes × audio: flags empty and corrupted transcripts (M59 check)
            --word-timestamps    decode with word timestamps on, as confidence highlighting does
          whisper-tokenizer      Fetches only the tokenizer into Models, never model weights
          whisper-offline        Loads the downloaded Whisper model from disk without WhisperKit.download and transcribes
                                 (run under `sandbox-exec -p '(version 1)(allow default)(deny network*)'` to prove it offline)

          Historical research (M44 gauntlet, M50 ensemble, M52 ambient-vocab) lives in
          the separate executable: swift run -c release ValidationHarnessResearch <mode>
        """)
    }
}
