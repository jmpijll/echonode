import FluidAudio
import Foundation
import HarnessCore
import WhisperKit

// M44's validation gauntlet, kept as reproducible research evidence rather than
// a standing mode: it generates the synthetic corpus via `say`, runs every item
// through every applicable engine using each engine's real construction, and
// writes a structured JSON report plus a running progress log to stdout. It
// reuses this machine's already-downloaded models (the same paths each engine's
// own code computes) so no new downloads happen and the real app's models are
// read, never modified.
//
// Run from the package directory: `swift run -c release ValidationHarnessResearch m44`
// Output: ./m44-report.json (overwritten each run)

struct ItemReport: Codable {
    let id: String
    let language: String
    let category: String
    let inputText: String
    var runs: [EngineRun] = []
}

func runM44Gauntlet() async throws {
    print("M44 validation gauntlet — \(corpus.count) corpus items")
    print("Loading models (reusing this machine's already-downloaded weights)...")

    async let parakeetTask = loadParakeet()
    async let whisperTask = loadWhisper()
    async let nemotronTask = loadNemotron()
    async let ctcTask = loadCTCVocabModel()

    let parakeet = try await parakeetTask
    print("  Parakeet loaded")
    let nemotron = try await nemotronTask
    print("  Nemotron loaded")
    let (ctc, ctcRealPathBugConfirmed) = try await ctcTask
    print("  CTC vocabulary model loaded (real-app tokenizer path bug confirmed: \(ctcRealPathBugConfirmed))")

    // WhisperKit's own ArgmaxCore cache-validation layer intermittently
    // throws `invalidMetadataError` trying to remove a stale
    // `*.metadata` sidecar under its own `.cache/huggingface/download`
    // tree — a different file each time, unrelated to this harness's
    // own code (confirmed: real model files and permissions are fine).
    // Retried a few times, but kept fully optional either way — a flaky
    // third-party cache shouldn't block validating the other 4 engines.
    var whisper: WhisperKit?
    var whisperAttempts = 0
    while whisper == nil, whisperAttempts < 3 {
        whisperAttempts += 1
        whisper = try? await (whisperAttempts == 1 ? whisperTask : loadWhisper())
        if whisper == nil {
            print("  Whisper load failed (attempt \(whisperAttempts)), retrying...")
        }
    }
    if whisper != nil {
        print("  Whisper loaded")
    } else {
        print("  Whisper unavailable after \(whisperAttempts) attempts — skipping it for this run")
    }

    var reports: [ItemReport] = []
    for (index, item) in corpus.enumerated() {
        print("[\(index + 1)/\(corpus.count)] \(item.id) (\(item.language)/\(item.category.rawValue))")
        var report = ItemReport(id: item.id, language: item.language, category: item.category.rawValue, inputText: item.text)
        do {
            let samples = try synthesize(text: item.text, voice: item.voice, trailingSilenceSeconds: item.trailingSilenceSeconds)

            var parakeetRun = await runParakeet(manager: parakeet, samples: samples, language: item.language)
            var whisperRun: EngineRun = if let pipe = whisper {
                await runWhisper(pipe: pipe, samples: samples, language: item.language, terms: [])
            } else {
                EngineRun(engine: "Whisper", error: "unavailable this run (see harness log)")
            }
            var appleRun = await runAppleSpeech(samples: samples, language: item.language, terms: [])
            var nemotronRun = await runNemotron(manager: nemotron, samples: samples, language: item.language, chunked: false)
            var appleStreamRun = await runAppleSpeechStreaming(samples: samples, language: item.language, terms: [], chunked: false)

            if let terms = item.vocabularyTerms {
                if let pipe = whisper {
                    let whisperBoosted = await runWhisper(pipe: pipe, samples: samples, language: item.language, terms: terms)
                    whisperRun.boostedTranscript = whisperBoosted.transcript
                }
                let appleBoosted = await runAppleSpeech(samples: samples, language: item.language, terms: terms)
                appleRun.boostedTranscript = appleBoosted.transcript
                let appleStreamBoosted = await runAppleSpeechStreaming(
                    samples: samples,
                    language: item.language,
                    terms: terms,
                    chunked: false
                )
                appleStreamRun.boostedTranscript = appleStreamBoosted.transcript

                let parakeetTimings = try? await { () -> [TokenTiming] in
                    var state = try await TdtDecoderState(decoderLayers: parakeet.decoderLayerCount)
                    let hint = Language(rawValue: item.language)
                    return try await parakeet.transcribe(samples, decoderState: &state, language: hint).tokenTimings ?? []
                }()
                if let parakeetTimings {
                    parakeetRun.boostedTranscript = await rescoreWithVocabulary(
                        transcript: parakeetRun.transcript, tokenTimings: parakeetTimings, audioSamples: samples, terms: terms,
                        ctc: ctc, ctcModelDirectory: ctc.directory
                    )
                }
                let (nemotronRaw, nemotronTimings) = await (try? nemotron.transcribe(samples, language: item.language)) ?? (nil, nil)
                if let nemotronRaw, let nemotronTimings {
                    nemotronRun.boostedTranscript = await rescoreWithVocabulary(
                        transcript: nemotronRaw, tokenTimings: nemotronTimings,
                        audioSamples: samples, terms: terms, ctc: ctc, ctcModelDirectory: ctc.directory
                    )
                }
            }

            if item.testChunkedStreaming {
                let nemotronChunked = await runNemotron(manager: nemotron, samples: samples, language: item.language, chunked: true)
                nemotronRun.chunkedTranscript = nemotronChunked.transcript
                let appleStreamChunked = await runAppleSpeechStreaming(
                    samples: samples,
                    language: item.language,
                    terms: [],
                    chunked: true
                )
                appleStreamRun.chunkedTranscript = appleStreamChunked.transcript
            }

            report.runs = [parakeetRun, whisperRun, appleRun, nemotronRun, appleStreamRun]
        } catch {
            report.runs = [EngineRun(engine: "ALL", error: "\(error)")]
        }
        reports.append(report)
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(reports)
    let outputURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("m44-report.json")
    try data.write(to: outputURL)
    print("\nDone. Report written to \(outputURL.path)")
}
